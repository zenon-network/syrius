import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart'
    show
        TargetPlatform,
        ValueListenable,
        ValueNotifier,
        defaultTargetPlatform,
        kIsWeb,
        visibleForTesting;
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:logging/logging.dart';
import 'package:mutex/mutex.dart';
import 'package:reown_core/crypto/crypto.dart';
import 'package:reown_core/events/events.dart';
import 'package:reown_core/events/events_tracker.dart';
import 'package:reown_core/heartbit/heartbeat.dart';
import 'package:reown_core/pairing/expirer.dart';
import 'package:reown_core/pairing/json_rpc_history.dart';
import 'package:reown_core/pairing/pairing.dart';
import 'package:reown_core/pairing/pairing_store.dart';
import 'package:reown_core/pairing/utils/json_rpc_utils.dart';
import 'package:reown_core/relay_client/message_tracker.dart';
import 'package:reown_core/relay_client/relay_client.dart';
import 'package:reown_core/relay_client/websocket/http_client.dart';
import 'package:reown_core/relay_client/websocket/i_http_client.dart';
import 'package:reown_core/reown_core.dart';
import 'package:reown_core/store/generic_store.dart';
import 'package:reown_core/store/i_store.dart';
import 'package:reown_core/store/link_mode_store.dart';
import 'package:reown_core/store/shared_prefs_store.dart';
import 'package:reown_core/verify/verify.dart';
import 'package:reown_core/verify/verify_store.dart';
import 'package:reown_walletkit/reown_walletkit.dart' show Event, EventArgs;
import 'package:zenon_syrius_wallet_flutter/services/encrypted_wallet_connect_store.dart';

/// Creates a [ReownCore] instance configured with [StickyFallbackSecureStore],
/// [SafeDisconnectPairing], and [ConfirmingRelayClient] before
/// [ReownCore.start] initializes storage, crypto, relay, and pairing.
///
/// When [coreStorage] is supplied (such as a per-wallet
/// [EncryptedWalletConnectStore]), all [ReownCore] metadata stores and
/// [StickyFallbackSecureStore]'s fallback store are rebound to [coreStorage] so
/// no WalletConnect session metadata or key material touches unencrypted
/// `SharedPreferences`.
ReownCore createDesktopReownCore({
  required String projectId,
  bool memoryStore = false,
  LogLevel logLevel = LogLevel.nothing,
  FlutterSecureStorage? secureStorage,
  IStore<Map<String, dynamic>>? coreStorage,
  bool? fallbackIsEncrypted,
  IHttpClient httpClient = const HttpWrapper(),
}) {
  final ReownCore core = ReownCore(
    projectId: projectId,
    memoryStore: coreStorage != null || memoryStore,
    logLevel: logLevel,
    httpClient: httpClient,
  );
  final RelayClient defaultRelayClient = core.relayClient as RelayClient;
  final Pairing defaultPairing = core.pairing as Pairing;

  if (coreStorage != null) {
    core
      ..storage = coreStorage
      ..expirer = Expirer(
        storage: coreStorage,
        context: StoreVersions.CONTEXT_EXPIRER,
        version: StoreVersions.VERSION_EXPIRER,
        fromJson: (dynamic value) => value as int,
      )
      ..events = Events(
        core: core,
        httpClient: httpClient,
        eventsTracker: EventsTracker(
          storage: coreStorage,
          context: StoreVersions.CONTEXT_EVENTS_TRACKER,
          version: StoreVersions.VERSION_EVENTS_TRACKER,
          fromJson: (dynamic value) => value as List<String>,
        ),
      )
      ..verify = Verify(
        core: core,
        httpClient: httpClient,
        verifyStore: VerifyStore(
          storage: coreStorage,
          context: StoreVersions.CONTEXT_VERIFY,
          version: StoreVersions.VERSION_VERIFY,
          fromJson: (dynamic value) => value as Map<String, dynamic>,
        ),
      )
      ..linkModeStore = LinkModeStore(
        storage: coreStorage,
        context: StoreVersions.CONTEXT_LINKMODE,
        version: StoreVersions.VERSION_LINKMODE,
        fromJson: (dynamic value) => value as List<String>,
      );
  }

  final Expirer resolvedExpirer = core.expirer as Expirer;
  core.expirer = _GuardedExpirer(
    storage: resolvedExpirer.storage,
    context: resolvedExpirer.context,
    version: resolvedExpirer.version,
    fromJson: resolvedExpirer.fromJson,
  );
  final HeartBeat defaultHeartBeat = core.heartbeat as HeartBeat;
  core.heartbeat = _GuardedHeartBeat(interval: defaultHeartBeat.interval);

  final IStore<Map<String, dynamic>> resolvedStorage = core.storage;
  final bool encryptedFallback =
      fallbackIsEncrypted ?? resolvedStorage is EncryptedWalletConnectStore;
  final StickyFallbackSecureStore stickyStore = StickyFallbackSecureStore(
    fallbackStorage: resolvedStorage,
    fallbackIsEncrypted: encryptedFallback,
    secureStorage:
        secureStorage ??
        MacOsKeychainFallbackSecureStorage(
          allowLegacyLoginKeychain: !encryptedFallback,
        ),
  );
  core.secureStorage = stickyStore;
  final GenericStore<String> keyChain = GenericStore<String>(
    storage: stickyStore,
    context: StoreVersions.CONTEXT_KEYCHAIN,
    version: StoreVersions.VERSION_KEYCHAIN,
    fromJson: (dynamic value) => value as String,
  );
  stickyStore.attachedKeyChain = keyChain;
  core
    ..crypto = Crypto(core: core, keyChain: keyChain)
    ..relayClient = ConfirmingRelayClient(
      core: core,
      messageTracker: coreStorage == null
          ? defaultRelayClient.messageTracker
          : MessageTracker(
              storage: resolvedStorage,
              context: StoreVersions.CONTEXT_MESSAGE_TRACKER,
              version: StoreVersions.VERSION_MESSAGE_TRACKER,
              fromJson: (dynamic value) =>
                  ReownCoreUtils.convertMapTo<String>(value),
            ),
      topicMap: coreStorage == null
          ? defaultRelayClient.topicMap
          : GenericStore<String>(
              storage: resolvedStorage,
              context: StoreVersions.CONTEXT_TOPIC_MAP,
              version: StoreVersions.VERSION_TOPIC_MAP,
              fromJson: (dynamic value) => value as String,
            ),
      socketHandler: defaultRelayClient.socketHandler,
    )
    ..pairing = SafeDisconnectPairing(
      core: core,
      pairings: coreStorage == null
          ? defaultPairing.pairings
          : PairingStore(
              storage: resolvedStorage,
              context: StoreVersions.CONTEXT_PAIRINGS,
              version: StoreVersions.VERSION_PAIRINGS,
              fromJson: (dynamic value) =>
                  PairingInfo.fromJson(value as Map<String, dynamic>),
            ),
      history: coreStorage == null
          ? defaultPairing.history
          : JsonRpcHistory(
              storage: resolvedStorage,
              context: StoreVersions.CONTEXT_JSON_RPC_HISTORY,
              version: StoreVersions.VERSION_JSON_RPC_HISTORY,
              fromJson: (dynamic value) =>
                  JsonRpcRecord.fromJson(value as Map<String, dynamic>),
            ),
      topicToReceiverPublicKey: coreStorage == null
          ? defaultPairing.topicToReceiverPublicKey
          : GenericStore<ReceiverPublicKey>(
              storage: resolvedStorage,
              context: StoreVersions.CONTEXT_TOPIC_TO_RECEIVER_PUBLIC_KEY,
              version: StoreVersions.VERSION_TOPIC_TO_RECEIVER_PUBLIC_KEY,
              fromJson: (dynamic value) =>
                  ReceiverPublicKey.fromJson(value as Map<String, dynamic>),
            ),
    );
  return core;
}

/// [RelayClient] subclass that reports per-call relay confirmation for
/// unsubscriptions and preserves subscription IDs across failed or offline
/// attempts.
///
/// In `reown_core` 1.5.1, [RelayClient.unsubscribe] catches JSON-RPC failures,
/// broadcasts [onRelayClientError], deletes the topic from [topicMap], and
/// returns normally (and silently returns `null` from `_sendJsonRpcRequest`
/// when disconnected). Deleting [topicMap] before confirmation also causes
/// subsequent retries to send an empty subscription ID (`''`).
///
/// Keeping [unsubscribe] non-throwing preserves upstream cleanup semantics for
/// `Pairing._deletePairing` and `SignEngine._deleteSession`, while
/// [unsubscribeWithConfirmation] and [hasUnconfirmedUnsubscribe] let callers
/// retain retries until the relay confirms `irn_unsubscribe` using the
/// preserved subscription ID.
class ConfirmingRelayClient extends RelayClient {
  /// Creates a [ConfirmingRelayClient] delegating storage and transport wiring
  /// to [RelayClient].
  ConfirmingRelayClient({
    required super.core,
    required super.messageTracker,
    required super.topicMap,
    super.socketHandler,
  });

  late final Event<EventArgs> _guardedOnRelayClientConnect = _guardedAsyncEvent(
    'onRelayClientConnect',
  );

  @override
  Event<EventArgs> get onRelayClientConnect => _guardedOnRelayClientConnect;

  static const int _maxTrackedTopics = 512;

  bool _isInitialized = false;
  int _operationSeq = 0;
  final Map<String, int> _latestConfirmedSubscribeSeq = <String, int>{};
  final Map<String, int> _latestUnsubscribeSeq = <String, int>{};
  final Map<String, int> _confirmedUnsubscribeSeq = <String, int>{};
  final Map<String, String> _preservedUnsubscribeIds = <String, String>{};
  final Set<String> _unconfirmedUnsubscribeTopics = <String>{};

  /// Whether the most recent unsubscribe attempt for [topic] has not yet been
  /// confirmed by the relay (and has not been superseded by a newer
  /// subscription).
  bool hasUnconfirmedUnsubscribe(String topic) =>
      _unconfirmedUnsubscribeTopics.contains(topic);

  /// Snapshot of all topics whose most recent unsubscribe has not yet been
  /// confirmed by the relay.
  Set<String> get unconfirmedUnsubscribeTopics =>
      Set<String>.unmodifiable(_unconfirmedUnsubscribeTopics);

  /// Preserved subscription ID retained for [topic] after an unconfirmed
  /// unsubscribe.
  String? preservedUnsubscribeId(String topic) =>
      _preservedUnsubscribeIds[topic];

  /// Restores a persisted relay [subscriptionId] for [topic] across a cold
  /// restart when local cleanup already removed [topic] from [topicMap] before
  /// the relay confirmed `irn_unsubscribe`.
  ///
  /// Does not overwrite an active subscription, an existing [topicMap] entry,
  /// or a fresher in-memory preserved ID.
  void restorePreservedUnsubscribeId({
    required String topic,
    required String subscriptionId,
  }) {
    if (topic.isEmpty || subscriptionId.isEmpty) {
      return;
    }
    if (_latestConfirmedSubscribeSeq.containsKey(topic) ||
        _preservedUnsubscribeIds.containsKey(topic)) {
      return;
    }
    String? mappedId;
    try {
      mappedId = topicMap.get(topic);
    } on Object {
      mappedId = null;
    }
    if (mappedId != null && mappedId.isNotEmpty) {
      return;
    }
    _preserveUnsubscribeId(topic, subscriptionId);
  }

  @override
  Future<void> init() async {
    await super.init();
    _isInitialized = true;
  }

  @override
  Future<String> subscribe({required SubscribeOptions options}) async {
    final int callSeq = ++_operationSeq;
    final String subscriptionId = await super.subscribe(options: options);
    if (subscriptionId.isNotEmpty) {
      _recordConfirmedSubscribe(options.topic, callSeq: callSeq);
    }
    return subscriptionId;
  }

  @override
  Future<void> unsubscribe({required String topic}) async {
    await unsubscribeWithConfirmation(topic: topic);
  }

  /// Sends `irn_unsubscribe` for [topic] when connected, returning `true` only
  /// when the relay confirms the JSON-RPC request.
  ///
  /// On RPC failure or when disconnected, the subscription ID is preserved so
  /// a later retry sends the original ID even after upstream local cleanup
  /// deletes the [topicMap] entry.
  Future<bool> unsubscribeWithConfirmation({required String topic}) async {
    if (!_isInitialized) {
      // ReownCoreError does not implement Error/Exception upstream.
      // ignore: only_throw_errors
      throw Errors.getInternalError(Errors.NOT_INITIALIZED);
    }

    core.logger.i('[ConfirmingRelayClient] unsubscribe, $topic');

    final int callSeq = ++_operationSeq;
    _setCappedSeq(_latestUnsubscribeSeq, topic, callSeq);
    final int confirmedSeqAtStart = _confirmedUnsubscribeSeq[topic] ?? 0;

    final String? mappedId = topicMap.get(topic);
    final String? preservedId = _preservedUnsubscribeIds[topic];
    final String id = (mappedId != null && mappedId.isNotEmpty)
        ? mappedId
        : (preservedId ?? '');

    if (id.isNotEmpty) {
      _preserveUnsubscribeId(topic, id);
    }

    bool confirmed = false;

    if (isConnected) {
      try {
        await sendUnsubscribeRpc(
          method:
              '${ReownConstants.RELAYER_DEFAULT_PROTOCOL}_'
              '${RelayClient.IRN_UNSUBSCRIBE}',
          parameters: <String, dynamic>{'topic': topic, 'id': id},
          id: JsonRpcUtils.payloadId(entropy: 6),
        );
        confirmed = true;
      } on Object catch (e, s) {
        core.logger.e(
          '[ConfirmingRelayClient], unsubscribe: $e',
          stackTrace: s,
        );
        onRelayClientError.broadcast(ErrorEvent(e));
      }
    }

    final int? latestSubscribeSeq = _latestConfirmedSubscribeSeq[topic];
    final bool replacedByNewSubscribe =
        latestSubscribeSeq != null && latestSubscribeSeq > callSeq;
    final String? currentMappedId = topicMap.get(topic);
    final bool mappedIdReplaced =
        latestSubscribeSeq == null &&
        currentMappedId != null &&
        currentMappedId.isNotEmpty &&
        currentMappedId != mappedId;

    if (confirmed) {
      _setCappedSeq(_confirmedUnsubscribeSeq, topic, callSeq);
      if (_preservedUnsubscribeIds[topic] == id) {
        _preservedUnsubscribeIds.remove(topic);
      }
      if (!replacedByNewSubscribe) {
        _unconfirmedUnsubscribeTopics.remove(topic);
      }
    } else if (!replacedByNewSubscribe && !mappedIdReplaced) {
      final bool confirmedByConcurrentCall =
          (_confirmedUnsubscribeSeq[topic] ?? 0) > confirmedSeqAtStart ||
          (id.isNotEmpty && _preservedUnsubscribeIds[topic] != id);
      if (!confirmedByConcurrentCall) {
        _unconfirmedUnsubscribeTopics.add(topic);
        _trimUnconfirmedTopics();
      }
    }

    if (!replacedByNewSubscribe && !mappedIdReplaced) {
      pendingSubscriptions.remove(topic)?.ignore();
      await topicMap.delete(topic);
      await messageTracker.delete(topic);
    }

    return confirmed;
  }

  /// Sends the raw JSON-RPC unsubscribe request over [jsonRPC].
  ///
  /// Exposed as a seam for deterministic unit tests without importing internal
  /// `reown_core` `src/` types.
  @visibleForTesting
  Future<dynamic> sendUnsubscribeRpc({
    required String method,
    required Map<String, dynamic> parameters,
    required int id,
  }) {
    return jsonRPC!.sendRequest(method, parameters, id);
  }

  void _recordConfirmedSubscribe(String topic, {required int callSeq}) {
    final int previousSeq = _latestConfirmedSubscribeSeq[topic] ?? 0;
    if (callSeq > previousSeq) {
      _setCappedSeq(_latestConfirmedSubscribeSeq, topic, callSeq);
    }
    if (callSeq > (_latestUnsubscribeSeq[topic] ?? 0)) {
      _preservedUnsubscribeIds.remove(topic);
      _unconfirmedUnsubscribeTopics.remove(topic);
    }
  }

  void _setCappedSeq(Map<String, int> map, String topic, int seq) {
    map.remove(topic);
    map[topic] = seq;
    if (map.length > _maxTrackedTopics) {
      map.remove(map.keys.first);
    }
  }

  void _preserveUnsubscribeId(String topic, String id) {
    _preservedUnsubscribeIds.remove(topic);
    _preservedUnsubscribeIds[topic] = id;
    if (_preservedUnsubscribeIds.length > _maxTrackedTopics) {
      _preservedUnsubscribeIds.remove(_preservedUnsubscribeIds.keys.first);
    }
  }

  void _trimUnconfirmedTopics() {
    while (_unconfirmedUnsubscribeTopics.length > _maxTrackedTopics) {
      _unconfirmedUnsubscribeTopics.remove(_unconfirmedUnsubscribeTopics.first);
    }
  }
}

final Logger _asyncListenerLogger = Logger('WalletConnectService');

GuardedEvent<T> _guardedAsyncEvent<T extends EventArgs>(String eventName) {
  return GuardedEvent<T>(
    onAsyncError: (Object error, StackTrace _) {
      _asyncListenerLogger.warning(
        'Suppressed async $eventName listener error '
        '(${_summarizeAsyncListenerError(error)})',
      );
    },
  );
}

String _summarizeAsyncListenerError(Object error) {
  if (error is ReownCoreError) {
    return 'ReownCoreError(code=${error.code})';
  }
  if (error is JsonRpcError) {
    return 'JsonRpcError(code=${error.code})';
  }
  return '${error.runtimeType}';
}

class _GuardedExpirer extends Expirer {
  _GuardedExpirer({
    required super.storage,
    required super.context,
    required super.version,
    required super.fromJson,
  });

  late final Event<ExpirationEvent> _guardedOnExpire = _guardedAsyncEvent(
    'onExpire',
  );

  @override
  Event<ExpirationEvent> get onExpire => _guardedOnExpire;
}

class _GuardedHeartBeat extends HeartBeat {
  _GuardedHeartBeat({required super.interval});

  late final Event<EventArgs> _guardedOnPulse = _guardedAsyncEvent('onPulse');

  @override
  Event<EventArgs> get onPulse => _guardedOnPulse;
}

/// [Event] subclass that attaches an async error handler to any [Future]
/// returned by an async subscriber without introducing a `runZonedGuarded`
/// error-zone boundary.
///
/// Upstream `Event.broadcast` invokes each handler synchronously and discards
/// its return value. When an async listener (such as `reown_sign`'s internal
/// `_onPairingDelete` handler) rejects asynchronously, the unhandled [Future]
/// would otherwise escape into the ambient zone.
class GuardedEvent<T extends EventArgs> extends Event<T> {
  /// Creates a [GuardedEvent] that reports suppressed async listener failures
  /// to [onAsyncError].
  GuardedEvent({String eventName = '', this.onAsyncError}) : super(eventName);

  /// Callback invoked when an async event subscriber rejects asynchronously.
  final void Function(Object error, StackTrace stackTrace)? onAsyncError;
  final Map<void Function(T args), List<void Function(T args)>>
  _wrappedHandlers = <void Function(T args), List<void Function(T args)>>{};

  @override
  void subscribe(void Function(T args) handler) {
    void wrapped(T args) {
      final Object? result = (handler as Object? Function(T))(args);
      if (result is Future<Object?>) {
        unawaited(
          result.then<void>(
            (_) {},
            onError: (Object error, StackTrace stackTrace) {
              onAsyncError?.call(error, stackTrace);
            },
          ),
        );
      }
    }

    _wrappedHandlers
        .putIfAbsent(handler, () => <void Function(T args)>[])
        .add(wrapped);
    super.subscribe(wrapped);
  }

  @override
  bool unsubscribe(void Function(T args) handler) {
    final List<void Function(T args)>? wrappedList = _wrappedHandlers[handler];
    if (wrappedList == null || wrappedList.isEmpty) {
      return super.unsubscribe(handler);
    }
    final void Function(T args) wrapped = wrappedList.removeAt(0);
    if (wrappedList.isEmpty) {
      _wrappedHandlers.remove(handler);
    }
    return super.unsubscribe(wrapped);
  }

  @override
  void unsubscribeAll() {
    _wrappedHandlers.clear();
    super.unsubscribeAll();
  }
}

/// [Pairing] subclass that attaches an error handler to the fire-and-forget
/// `wc_pairingDelete` request sent by [disconnect] and guards async
/// [onPairingDelete] / [onPairingExpire] listeners (such as `reown_sign`'s
/// internal `_onPairingDelete` handler).
///
/// In `reown_core` 1.5.1, [Pairing.disconnect] invokes `sendRequest(...)`
/// without awaiting it or attaching an error handler, allowing an offline or
/// failing relay to surface an unhandled async error. Overriding [disconnect]
/// runs entirely in the caller's zone (avoiding cross-error-zone hangs or
/// capturing long-lived relay callbacks) while preserving upstream validation,
/// store deletion, and `onPairingDelete` broadcast semantics.
class SafeDisconnectPairing extends Pairing {
  /// Creates a [SafeDisconnectPairing] delegating storage and core wiring to
  /// [Pairing].
  SafeDisconnectPairing({
    required super.core,
    required super.pairings,
    required super.history,
    required super.topicToReceiverPublicKey,
  });

  static final Logger _logger = Logger('WalletConnectService');

  bool _isInitialized = false;

  late final Event<PairingEvent> _guardedOnPairingDelete = _guardedAsyncEvent(
    'onPairingDelete',
      );

  late final Event<PairingEvent> _guardedOnPairingExpire = _guardedAsyncEvent(
    'onPairingExpire',
      );

  @override
  Event<PairingEvent> get onPairingDelete => _guardedOnPairingDelete;

  @override
  Event<PairingEvent> get onPairingExpire => _guardedOnPairingExpire;

  @override
  Future<void> init() async {
    await super.init();
    _isInitialized = true;
  }

  @override
  Future<void> disconnect({required String topic}) async {
    if (!_isInitialized) {
      // ReownCoreError does not implement Error/Exception upstream.
      // ignore: only_throw_errors
      throw Errors.getInternalError(Errors.NOT_INITIALIZED);
    }

    core.logger.i('[SafeDisconnectPairing] disconnect $topic');

    await isValidPairingTopic(topic: topic);
    if (pairings.has(topic)) {
      // Send the request to delete the pairing without blocking local cleanup,
      // attaching an error handler so asynchronous relay/crypto failures never
      // escape as unhandled zone errors or leak secret material into logs.
      try {
        unawaited(
          sendRequest(
            topic,
            MethodConstants.WC_PAIRING_DELETE,
            Errors.getSdkError(Errors.USER_DISCONNECTED).toJson(),
          ).then<void>(
            (_) {},
            onError: (Object error, StackTrace _) {
              _logSuppressedSendRequestError(topic: topic, error: error);
            },
          ),
        );
      } on Object catch (error) {
        _logSuppressedSendRequestError(topic: topic, error: error);
      }

      await pairings.delete(topic);
      onPairingDelete.broadcast(PairingEvent(topic: topic));
    }
  }

  void _logSuppressedSendRequestError({
    required String topic,
    required Object error,
  }) {
    _logger.fine(
      'Suppressed unawaited wc_pairingDelete sendRequest error for topic '
      '$topic (${_summarizeError(error)})',
    );
  }

  String _summarizeError(Object error) {
    if (error is ReownCoreError) {
      return 'ReownCoreError(code=${error.code})';
    }
    if (error is JsonRpcError) {
      return 'JsonRpcError(code=${error.code})';
    }
    return '${error.runtimeType}';
  }
}

enum _MacOsKeychainMode { unresolved, dataProtection, legacyLogin, unavailable }

/// Exception thrown by [PurgeGatedSecureStorage] when a wallet's OS keychain
/// namespace is covered by an unresolved purge from a prior reset/deletion and
/// must not be read or written until that purge completes.
class PendingOsPurgeBlockedException implements Exception {
  /// Creates a [PendingOsPurgeBlockedException].
  const PendingOsPurgeBlockedException(this.message);

  /// Human-readable reason.
  final String message;

  @override
  String toString() => 'PendingOsPurgeBlockedException: $message';
}

/// [FlutterSecureStorage] decorator that blocks all OS keychain operations for
/// a wallet namespace while an unresolved reset/deletion purge covering that
/// wallet remains pending.
class PurgeGatedSecureStorage extends FlutterSecureStorage {
  /// Creates a [PurgeGatedSecureStorage].
  PurgeGatedSecureStorage({required this.delegate, required this.isBlocked});

  /// Wrapped OS secure storage delegate.
  final FlutterSecureStorage delegate;

  /// Predicate returning `true` while OS access for this namespace must stay
  /// blocked pending purge completion.
  final bool Function() isBlocked;

  void _checkUnblocked() {
    if (isBlocked()) {
      throw const PendingOsPurgeBlockedException(
        'OS keychain namespace is blocked pending completion of an unresolved '
        'purge',
      );
    }
  }

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    _checkUnblocked();
    await delegate.write(
      key: key,
      value: value,
      iOptions: iOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      mOptions: mOptions,
      wOptions: wOptions,
    );
  }

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    _checkUnblocked();
    return await delegate.read(
      key: key,
      iOptions: iOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      mOptions: mOptions,
      wOptions: wOptions,
    );
  }

  @override
  Future<bool> containsKey({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    _checkUnblocked();
    return await delegate.containsKey(
      key: key,
      iOptions: iOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      mOptions: mOptions,
      wOptions: wOptions,
    );
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    _checkUnblocked();
    await delegate.delete(
      key: key,
      iOptions: iOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      mOptions: mOptions,
      wOptions: wOptions,
    );
  }

  @override
  Future<Map<String, String>> readAll({
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    _checkUnblocked();
    return await delegate.readAll(
      iOptions: iOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      mOptions: mOptions,
      wOptions: wOptions,
    );
  }

  @override
  Future<void> deleteAll({
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    _checkUnblocked();
    await delegate.deleteAll(
      iOptions: iOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      mOptions: mOptions,
      wOptions: wOptions,
    );
  }
}

/// [FlutterSecureStorage] decorator that namespaces all keys under a specific
/// wallet identifier (`wc_wallet_<walletId>:`) so multiple wallets sharing OS
/// secure storage (e.g. signed macOS Data Protection Keychain, Linux
/// `libsecret`, or Windows Credential Manager) remain isolated on switch/wipe.
class WalletScopedSecureStorage extends FlutterSecureStorage {
  /// Creates a [WalletScopedSecureStorage] delegating to [_delegate].
  WalletScopedSecureStorage({
    required String walletId,
    required FlutterSecureStorage delegate,
    this.allowLegacyUnscopedMigration = false,
  }) : normalizedWalletId = EncryptedWalletConnectStore.normalizeWalletId(
         walletId,
       ),
       // ignore: prefer_initializing_formals, kept as public `delegate` param.
       _delegate = delegate;

  /// Normalized wallet identifier owning this namespace.
  final String normalizedWalletId;

  /// Whether [readAll] may adopt and remove pre-upgrade unscoped `wc@2:core:*`
  /// entries from [_delegate] on first load when no wallet-scoped entries exist
  /// yet.
  final bool allowLegacyUnscopedMigration;

  final FlutterSecureStorage _delegate;
  final Mutex _migrationMutex = Mutex();
  bool _noUnverifiedMarker = false;

  Future<T> _protectMigration<T>(Future<T> Function() action) =>
      allowLegacyUnscopedMigration ? _migrationMutex.protect(action) : action();

  /// Underlying [FlutterSecureStorage] delegate.
  @visibleForTesting
  FlutterSecureStorage get delegate => _delegate;

  /// Key prefix isolating this wallet's entries inside [_delegate].
  String get keyPrefix => 'wc_wallet_$normalizedWalletId:';

  /// Internal wallet-scoped marker confirming that all legacy unscoped
  /// `wc@2:core:*` entries were copied, verified, and removed from [_delegate].
  static const String legacyMigrationCompleteSuffix =
      'legacy_unscoped_migrated';

  /// Internal wallet-scoped write-ahead marker listing legacy keys whose
  /// scoped copy started and has not yet passed read-back verification.
  static const String legacyMigrationUnverifiedSuffix =
      'legacy_unscoped_unverified';

  /// Internal wallet-scoped deletion-intent marker listing legacy keys whose
  /// scoped copy was deleted before legacy original cleanup completed.
  static const String legacyMigrationDeletedSuffix = 'legacy_unscoped_deleted';

  /// Internal wallet-scoped deletion-intent marker indicating that [deleteAll]
  /// cleared this migration owner's scoped entries while legacy originals
  /// remained unremoved.
  static const String legacyMigrationClearedAllSuffix =
      'legacy_unscoped_cleared_all';

  /// Full storage key of the legacy migration completion marker for this
  /// wallet.
  String get legacyMigrationCompleteKey =>
      '$keyPrefix$legacyMigrationCompleteSuffix';

  /// Full storage key of the write-ahead unverified legacy migration set for
  /// this wallet.
  String get legacyMigrationUnverifiedKey =>
      '$keyPrefix$legacyMigrationUnverifiedSuffix';

  /// Full storage key of the deleted legacy key intent set for this wallet.
  String get legacyMigrationDeletedKey =>
      '$keyPrefix$legacyMigrationDeletedSuffix';

  /// Full storage key of the cleared-all legacy intent marker for this wallet.
  String get legacyMigrationClearedAllKey =>
      '$keyPrefix$legacyMigrationClearedAllSuffix';

  bool _isInternalMigrationMarkerSuffix(String unscopedKey) =>
      unscopedKey == legacyMigrationCompleteSuffix ||
      unscopedKey == legacyMigrationUnverifiedSuffix ||
      unscopedKey == legacyMigrationDeletedSuffix ||
      unscopedKey == legacyMigrationClearedAllSuffix ||
      unscopedKey == MacOsKeychainFallbackSecureStorage.secureStoreProbeKey;

  /// Deletes all WalletConnect-scoped (`wc_wallet_*`) and legacy unscoped
  /// (`wc@2:core:*`) entries from [delegate] and verifies that none remain.
  ///
  /// Throws on any enumeration, deletion, or read-back verification error so
  /// callers never mistake a failed OS keychain operation for proof of erasure.
  static Future<void> purgeAllWalletConnectEntries(
    FlutterSecureStorage delegate, {
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    final Map<String, String> all = await delegate.readAll(
      iOptions: iOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      mOptions: mOptions,
      wOptions: wOptions,
    );
    final List<String> targets = all.keys
        .where(
          (String k) =>
              k.startsWith('wc_wallet_') ||
              k.startsWith(ReownConstants.CORE_STORAGE_PREFIX),
        )
        .toList();
    for (final String rawKey in targets) {
      await delegate.delete(
        key: rawKey,
        iOptions: iOptions,
        aOptions: aOptions,
        lOptions: lOptions,
        webOptions: webOptions,
        mOptions: mOptions,
        wOptions: wOptions,
      );
      final String? remaining = await delegate.read(
        key: rawKey,
        iOptions: iOptions,
        aOptions: aOptions,
        lOptions: lOptions,
        webOptions: webOptions,
        mOptions: mOptions,
        wOptions: wOptions,
      );
      if (remaining != null) {
        throw StateError(
          'OS secure storage delete verification failed for $rawKey',
        );
      }
    }
  }

  String _scopeKey(String key) =>
      key.startsWith(keyPrefix) ? key : '$keyPrefix$key';

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) => _protectMigration(() async {
    if (value == null) {
      await _deleteLocked(
        key: key,
        iOptions: iOptions,
        aOptions: aOptions,
        lOptions: lOptions,
        webOptions: webOptions,
        mOptions: mOptions,
        wOptions: wOptions,
      );
      return;
    }
    final String scopedKey = _scopeKey(key);
    await _delegate.write(
      key: scopedKey,
      value: value,
      iOptions: iOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      mOptions: mOptions,
      wOptions: wOptions,
    );
    if (!allowLegacyUnscopedMigration || _noUnverifiedMarker) {
      return;
    }
    final String unscopedKey = key.startsWith(keyPrefix)
        ? key.substring(keyPrefix.length)
        : key;
    if (_isInternalMigrationMarkerSuffix(unscopedKey)) {
      return;
    }
    final String? rawMarker = await _delegate.read(
      key: legacyMigrationUnverifiedKey,
      iOptions: iOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      mOptions: mOptions,
      wOptions: wOptions,
    );
    if (rawMarker == null) {
      _noUnverifiedMarker = true;
      return;
    }
    final Set<String> unverified = <String>{};
    try {
      final Object? decoded = jsonDecode(rawMarker);
      if (decoded is! List<dynamic>) {
        return;
      }
      for (final Object? item in decoded) {
        if (item is String && item.isNotEmpty) {
          unverified.add(item);
        }
      }
    } on Object {
      return;
    }
    if (!unverified.contains(unscopedKey)) {
      return;
    }
    // Verify the regular write durably succeeded before recording that it
    // supersedes a previously failed legacy copy.
    final String? readBack = await _delegate.read(
      key: scopedKey,
      iOptions: iOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      mOptions: mOptions,
      wOptions: wOptions,
    );
    if (readBack != value) {
      return;
    }
    unverified.remove(unscopedKey);
    if (unverified.isEmpty) {
      await _delegate.delete(
        key: legacyMigrationUnverifiedKey,
        iOptions: iOptions,
        aOptions: aOptions,
        lOptions: lOptions,
        webOptions: webOptions,
        mOptions: mOptions,
        wOptions: wOptions,
      );
      final String? remainingMarker = await _delegate.read(
        key: legacyMigrationUnverifiedKey,
        iOptions: iOptions,
        aOptions: aOptions,
        lOptions: lOptions,
        webOptions: webOptions,
        mOptions: mOptions,
        wOptions: wOptions,
      );
      if (remainingMarker != null) {
        _noUnverifiedMarker = false;
        throw StateError(
          'OS secure storage delete verification failed for '
          '$legacyMigrationUnverifiedKey',
        );
      }
      _noUnverifiedMarker = true;
    } else {
      final List<String> sorted = unverified.toList()..sort();
      final String encoded = jsonEncode(sorted);
      await _delegate.write(
        key: legacyMigrationUnverifiedKey,
        value: encoded,
        iOptions: iOptions,
        aOptions: aOptions,
        lOptions: lOptions,
        webOptions: webOptions,
        mOptions: mOptions,
        wOptions: wOptions,
      );
      final String? updatedMarker = await _delegate.read(
        key: legacyMigrationUnverifiedKey,
        iOptions: iOptions,
        aOptions: aOptions,
        lOptions: lOptions,
        webOptions: webOptions,
        mOptions: mOptions,
        wOptions: wOptions,
      );
      if (updatedMarker != encoded) {
        _noUnverifiedMarker = false;
        throw StateError(
          'OS secure storage write verification failed for '
          '$legacyMigrationUnverifiedKey',
        );
      }
    }
  });

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) => _delegate.read(
    key: _scopeKey(key),
    iOptions: iOptions,
    aOptions: aOptions,
    lOptions: lOptions,
    webOptions: webOptions,
    mOptions: mOptions,
    wOptions: wOptions,
  );

  @override
  Future<bool> containsKey({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) => _delegate.containsKey(
    key: _scopeKey(key),
    iOptions: iOptions,
    aOptions: aOptions,
    lOptions: lOptions,
    webOptions: webOptions,
    mOptions: mOptions,
    wOptions: wOptions,
  );

  Future<void> _deleteLocked({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    final String scopedKey = _scopeKey(key);
    final String unscopedKey = key.startsWith(keyPrefix)
        ? key.substring(keyPrefix.length)
        : key;
    if (allowLegacyUnscopedMigration &&
        !_isInternalMigrationMarkerSuffix(unscopedKey) &&
        unscopedKey.startsWith(ReownConstants.CORE_STORAGE_PREFIX)) {
      final String? completed = await _delegate.read(
        key: legacyMigrationCompleteKey,
        iOptions: iOptions,
        aOptions: aOptions,
        lOptions: lOptions,
        webOptions: webOptions,
        mOptions: mOptions,
        wOptions: wOptions,
      );
      if (completed != 'true') {
        final String? rawDeleted = await _delegate.read(
          key: legacyMigrationDeletedKey,
          iOptions: iOptions,
          aOptions: aOptions,
          lOptions: lOptions,
          webOptions: webOptions,
          mOptions: mOptions,
          wOptions: wOptions,
        );
        final Set<String> deletedSet = <String>{};
        if (rawDeleted != null && rawDeleted.isNotEmpty) {
          final Object? decoded = jsonDecode(rawDeleted);
          if (decoded is! List<dynamic>) {
            throw StateError(
              'Malformed legacy migration deletion marker '
              '$legacyMigrationDeletedKey',
            );
          }
          for (final Object? item in decoded) {
            if (item is String && item.isNotEmpty) {
              deletedSet.add(item);
            }
          }
        }
        if (deletedSet.add(unscopedKey)) {
          final List<String> sorted = deletedSet.toList()..sort();
          final String encoded = jsonEncode(sorted);
          await _delegate.write(
            key: legacyMigrationDeletedKey,
            value: encoded,
            iOptions: iOptions,
            aOptions: aOptions,
            lOptions: lOptions,
            webOptions: webOptions,
            mOptions: mOptions,
            wOptions: wOptions,
          );
          final String? readBack = await _delegate.read(
            key: legacyMigrationDeletedKey,
            iOptions: iOptions,
            aOptions: aOptions,
            lOptions: lOptions,
            webOptions: webOptions,
            mOptions: mOptions,
            wOptions: wOptions,
          );
          if (readBack != encoded) {
            throw StateError(
              'OS secure storage write verification failed for '
              '$legacyMigrationDeletedKey',
            );
          }
        }
        if (!_noUnverifiedMarker) {
          final String? rawUnverified = await _delegate.read(
            key: legacyMigrationUnverifiedKey,
            iOptions: iOptions,
            aOptions: aOptions,
            lOptions: lOptions,
            webOptions: webOptions,
            mOptions: mOptions,
            wOptions: wOptions,
          );
          if (rawUnverified == null) {
            _noUnverifiedMarker = true;
          } else {
            final Set<String> unverified = <String>{};
            bool parsedValid = false;
            try {
              final Object? decoded = jsonDecode(rawUnverified);
              if (decoded is List<dynamic>) {
                parsedValid = true;
                for (final Object? item in decoded) {
                  if (item is String && item.isNotEmpty) {
                    unverified.add(item);
                  }
                }
              }
            } on Object {
              parsedValid = false;
            }
            if (parsedValid && unverified.remove(unscopedKey)) {
              if (unverified.isEmpty) {
                await _delegate.delete(
                  key: legacyMigrationUnverifiedKey,
                  iOptions: iOptions,
                  aOptions: aOptions,
                  lOptions: lOptions,
                  webOptions: webOptions,
                  mOptions: mOptions,
                  wOptions: wOptions,
                );
                final String? remaining = await _delegate.read(
                  key: legacyMigrationUnverifiedKey,
                  iOptions: iOptions,
                  aOptions: aOptions,
                  lOptions: lOptions,
                  webOptions: webOptions,
                  mOptions: mOptions,
                  wOptions: wOptions,
                );
                if (remaining != null) {
                  _noUnverifiedMarker = false;
                  throw StateError(
                    'OS secure storage delete verification failed for '
                    '$legacyMigrationUnverifiedKey',
                  );
                }
                _noUnverifiedMarker = true;
              } else {
                final List<String> sorted = unverified.toList()..sort();
                final String encoded = jsonEncode(sorted);
                await _delegate.write(
                  key: legacyMigrationUnverifiedKey,
                  value: encoded,
                  iOptions: iOptions,
                  aOptions: aOptions,
                  lOptions: lOptions,
                  webOptions: webOptions,
                  mOptions: mOptions,
                  wOptions: wOptions,
                );
                final String? readBack = await _delegate.read(
                  key: legacyMigrationUnverifiedKey,
                  iOptions: iOptions,
                  aOptions: aOptions,
                  lOptions: lOptions,
                  webOptions: webOptions,
                  mOptions: mOptions,
                  wOptions: wOptions,
                );
                if (readBack != encoded) {
                  _noUnverifiedMarker = false;
                  throw StateError(
                    'OS secure storage write verification failed for '
                    '$legacyMigrationUnverifiedKey',
                  );
                }
              }
            }
          }
        }
      }
    }
    await _delegate.delete(
      key: scopedKey,
      iOptions: iOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      mOptions: mOptions,
      wOptions: wOptions,
    );
    final String? remainingScoped = await _delegate.read(
      key: scopedKey,
      iOptions: iOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      mOptions: mOptions,
      wOptions: wOptions,
    );
    if (remainingScoped != null) {
      throw StateError(
        'OS secure storage delete verification failed for $scopedKey',
      );
    }
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) => _protectMigration(
    () => _deleteLocked(
      key: key,
      iOptions: iOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      mOptions: mOptions,
      wOptions: wOptions,
    ),
  );

  @override
  Future<Map<String, String>> readAll({
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) => _protectMigration(() async {
    final Map<String, String> all = await _delegate.readAll(
      iOptions: iOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      mOptions: mOptions,
      wOptions: wOptions,
    );
    final Map<String, String> scoped = <String, String>{};
    final Map<String, String> legacyUnscoped = <String, String>{};
    bool migrationCompleted = false;
    bool clearedAll = false;
    String? rawUnverifiedMarker;
    String? rawDeletedMarker;
    for (final MapEntry<String, String> entry in all.entries) {
      if (entry.key == legacyMigrationCompleteKey) {
        migrationCompleted = entry.value == 'true';
        continue;
      }
      if (entry.key == legacyMigrationUnverifiedKey) {
        rawUnverifiedMarker = entry.value;
        continue;
      }
      if (entry.key == legacyMigrationDeletedKey) {
        rawDeletedMarker = entry.value;
        continue;
      }
      if (entry.key == legacyMigrationClearedAllKey) {
        clearedAll = entry.value == 'true';
        continue;
      }
      if (entry.key.startsWith(keyPrefix)) {
        scoped[entry.key.substring(keyPrefix.length)] = entry.value;
      } else if (allowLegacyUnscopedMigration &&
          entry.key.startsWith(ReownConstants.CORE_STORAGE_PREFIX) &&
          entry.key != MacOsKeychainFallbackSecureStorage.secureStoreProbeKey) {
        legacyUnscoped[entry.key] = entry.value;
      }
    }

    if (allowLegacyUnscopedMigration &&
        !migrationCompleted &&
        (legacyUnscoped.isNotEmpty ||
            rawDeletedMarker != null ||
            clearedAll)) {
      final Set<String> unverifiedKeys = <String>{};
      if (rawUnverifiedMarker != null) {
        try {
          final Object? decoded = jsonDecode(rawUnverifiedMarker);
          if (decoded is List<dynamic>) {
            for (final Object? item in decoded) {
              if (item is String && item.isNotEmpty) {
                unverifiedKeys.add(item);
              }
            }
          } else {
            unverifiedKeys.addAll(legacyUnscoped.keys);
          }
        } on Object {
          // Malformed marker: fail closed and re-verify all legacy keys before
          // deleting any legacy originals.
          unverifiedKeys.addAll(legacyUnscoped.keys);
        }
      }

      final Set<String> deletedKeys = <String>{};
      bool deletedMarkerMalformed = false;
      if (rawDeletedMarker != null && rawDeletedMarker.isNotEmpty) {
        try {
          final Object? decoded = jsonDecode(rawDeletedMarker);
          if (decoded is List<dynamic>) {
            for (final Object? item in decoded) {
              if (item is String && item.isNotEmpty) {
                deletedKeys.add(item);
              }
            }
          } else {
            deletedMarkerMalformed = true;
          }
        } on Object {
          deletedMarkerMalformed = true;
        }
      }

      Future<bool> persistUnverifiedMarker() async {
        try {
          if (unverifiedKeys.isEmpty) {
            if (rawUnverifiedMarker != null) {
              await _delegate.delete(
                key: legacyMigrationUnverifiedKey,
                iOptions: iOptions,
                aOptions: aOptions,
                lOptions: lOptions,
                webOptions: webOptions,
                mOptions: mOptions,
                wOptions: wOptions,
              );
              final String? remaining = await _delegate.read(
                key: legacyMigrationUnverifiedKey,
                iOptions: iOptions,
                aOptions: aOptions,
                lOptions: lOptions,
                webOptions: webOptions,
                mOptions: mOptions,
                wOptions: wOptions,
              );
              if (remaining != null) {
                _noUnverifiedMarker = false;
                return false;
              }
              rawUnverifiedMarker = null;
            }
            _noUnverifiedMarker = true;
            return true;
          }
          _noUnverifiedMarker = false;
          final List<String> sorted = unverifiedKeys.toList()..sort();
          final String encoded = jsonEncode(sorted);
          await _delegate.write(
            key: legacyMigrationUnverifiedKey,
            value: encoded,
            iOptions: iOptions,
            aOptions: aOptions,
            lOptions: lOptions,
            webOptions: webOptions,
            mOptions: mOptions,
            wOptions: wOptions,
          );
          final String? readBack = await _delegate.read(
            key: legacyMigrationUnverifiedKey,
            iOptions: iOptions,
            aOptions: aOptions,
            lOptions: lOptions,
            webOptions: webOptions,
            mOptions: mOptions,
            wOptions: wOptions,
          );
          if (readBack != encoded) {
            return false;
          }
          rawUnverifiedMarker = encoded;
          return true;
        } on Object {
          return false;
        }
      }

      Future<bool> persistDeletedMarker() async {
        if (deletedMarkerMalformed) {
          return false;
        }
        try {
          if (deletedKeys.isEmpty) {
            if (rawDeletedMarker != null) {
              await _delegate.delete(
                key: legacyMigrationDeletedKey,
                iOptions: iOptions,
                aOptions: aOptions,
                lOptions: lOptions,
                webOptions: webOptions,
                mOptions: mOptions,
                wOptions: wOptions,
              );
              final String? remaining = await _delegate.read(
                key: legacyMigrationDeletedKey,
                iOptions: iOptions,
                aOptions: aOptions,
                lOptions: lOptions,
                webOptions: webOptions,
                mOptions: mOptions,
                wOptions: wOptions,
              );
              if (remaining != null) {
                return false;
              }
              rawDeletedMarker = null;
            }
            return true;
          }
          final List<String> sorted = deletedKeys.toList()..sort();
          final String encoded = jsonEncode(sorted);
          await _delegate.write(
            key: legacyMigrationDeletedKey,
            value: encoded,
            iOptions: iOptions,
            aOptions: aOptions,
            lOptions: lOptions,
            webOptions: webOptions,
            mOptions: mOptions,
            wOptions: wOptions,
          );
          final String? readBack = await _delegate.read(
            key: legacyMigrationDeletedKey,
            iOptions: iOptions,
            aOptions: aOptions,
            lOptions: lOptions,
            webOptions: webOptions,
            mOptions: mOptions,
            wOptions: wOptions,
          );
          if (readBack != encoded) {
            return false;
          }
          rawDeletedMarker = encoded;
          return true;
        } on Object {
          return false;
        }
      }

      if (legacyUnscoped.isEmpty) {
        if (clearedAll) {
          try {
            await _delegate.delete(
              key: legacyMigrationClearedAllKey,
              iOptions: iOptions,
              aOptions: aOptions,
              lOptions: lOptions,
              webOptions: webOptions,
              mOptions: mOptions,
              wOptions: wOptions,
            );
          } on Object {
            // Best-effort cleanup when no legacy originals remain.
          }
        }
        deletedKeys.clear();
        await persistDeletedMarker();
        return scoped;
      }

      bool allCopied = true;
      if (!clearedAll && !deletedMarkerMalformed) {
        for (final MapEntry<String, String> entry in legacyUnscoped.entries) {
          if (deletedKeys.contains(entry.key)) {
            // Honor recorded scoped deletion intent: never restore a deleted
            // legacy original (and preserve any newer value written later).
            continue;
          }
          final bool previouslyUnverified = unverifiedKeys.contains(entry.key);
          if (scoped.containsKey(entry.key) && !previouslyUnverified) {
            // Preserve genuinely pre-existing or newer wallet-scoped values
            // that are not marked as an unverified incomplete copy.
            continue;
          }
          // Write-ahead: record this key as unverified BEFORE writing its
          // scoped copy so a failed or corrupt write is never mistaken for a
          // newer scoped value on the next pass.
          if (!previouslyUnverified) {
            unverifiedKeys.add(entry.key);
            if (!await persistUnverifiedMarker()) {
              allCopied = false;
              break;
            }
          }
          final String targetKey = _scopeKey(entry.key);
          try {
            await _delegate.write(
              key: targetKey,
              value: entry.value,
              iOptions: iOptions,
              aOptions: aOptions,
              lOptions: lOptions,
              webOptions: webOptions,
              mOptions: mOptions,
              wOptions: wOptions,
            );
            final String? verified = await _delegate.read(
              key: targetKey,
              iOptions: iOptions,
              aOptions: aOptions,
              lOptions: lOptions,
              webOptions: webOptions,
              mOptions: mOptions,
              wOptions: wOptions,
            );
            if (verified != entry.value) {
              scoped.remove(entry.key);
              allCopied = false;
              break;
            }
          } on Object {
            scoped.remove(entry.key);
            allCopied = false;
            break;
          }
          scoped[entry.key] = entry.value;
          unverifiedKeys.remove(entry.key);
          if (!await persistUnverifiedMarker()) {
            allCopied = false;
            break;
          }
        }
      }

      final bool canDeleteAllLegacy =
          clearedAll ||
          (allCopied && unverifiedKeys.isEmpty && !deletedMarkerMalformed);
      final Iterable<String> keysToDelete = canDeleteAllLegacy
          ? legacyUnscoped.keys
          : legacyUnscoped.keys.where(deletedKeys.contains);
      bool allLegacyDeleted = canDeleteAllLegacy;
      bool deletedSetChanged = false;
      for (final String legacyKey in keysToDelete) {
        try {
          await _delegate.delete(
            key: legacyKey,
            iOptions: iOptions,
            aOptions: aOptions,
            lOptions: lOptions,
            webOptions: webOptions,
            mOptions: mOptions,
            wOptions: wOptions,
          );
          final String? remaining = await _delegate.read(
            key: legacyKey,
            iOptions: iOptions,
            aOptions: aOptions,
            lOptions: lOptions,
            webOptions: webOptions,
            mOptions: mOptions,
            wOptions: wOptions,
          );
          if (remaining != null) {
            allLegacyDeleted = false;
          } else if (deletedKeys.remove(legacyKey)) {
            deletedSetChanged = true;
          }
        } on Object {
          allLegacyDeleted = false;
        }
      }
      // Prune deletedKeys entries whose legacy originals no longer exist in
      // `all` only once we know all remaining legacy originals are handled.
      if (deletedSetChanged) {
        await persistDeletedMarker();
      }
      if (canDeleteAllLegacy && allLegacyDeleted) {
        bool completeWritten = false;
        try {
          await _delegate.write(
            key: legacyMigrationCompleteKey,
            value: 'true',
            iOptions: iOptions,
            aOptions: aOptions,
            lOptions: lOptions,
            webOptions: webOptions,
            mOptions: mOptions,
            wOptions: wOptions,
          );
          final String? verifiedComplete = await _delegate.read(
            key: legacyMigrationCompleteKey,
            iOptions: iOptions,
            aOptions: aOptions,
            lOptions: lOptions,
            webOptions: webOptions,
            mOptions: mOptions,
            wOptions: wOptions,
          );
          completeWritten = verifiedComplete == 'true';
        } on Object {
          completeWritten = false;
        }
        if (completeWritten) {
          if (clearedAll) {
            try {
              await _delegate.delete(
                key: legacyMigrationClearedAllKey,
                iOptions: iOptions,
                aOptions: aOptions,
                lOptions: lOptions,
                webOptions: webOptions,
                mOptions: mOptions,
                wOptions: wOptions,
              );
            } on Object {
              // Completion marker already persisted.
            }
          }
          if (rawDeletedMarker != null) {
            deletedKeys.clear();
            await persistDeletedMarker();
          }
        }
      }
    }

    return scoped;
  });

  @override
  Future<void> deleteAll({
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) => _protectMigration(() async {
    final Map<String, String> all = await _delegate.readAll(
      iOptions: iOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      mOptions: mOptions,
      wOptions: wOptions,
    );
    final bool migrationCompleted = all[legacyMigrationCompleteKey] == 'true';
    final List<String> legacyUnscopedKeys = allowLegacyUnscopedMigration
        ? all.keys
              .where(
                (String k) =>
                    !k.startsWith(keyPrefix) &&
                    k.startsWith(ReownConstants.CORE_STORAGE_PREFIX) &&
                    k != MacOsKeychainFallbackSecureStorage.secureStoreProbeKey,
              )
              .toList()
        : const <String>[];
    final bool preserveClearedIntent =
        allowLegacyUnscopedMigration &&
        !migrationCompleted &&
        legacyUnscopedKeys.isNotEmpty;
    if (preserveClearedIntent) {
      await _delegate.write(
        key: legacyMigrationClearedAllKey,
        value: 'true',
        iOptions: iOptions,
        aOptions: aOptions,
        lOptions: lOptions,
        webOptions: webOptions,
        mOptions: mOptions,
        wOptions: wOptions,
      );
      final String? verifiedIntent = await _delegate.read(
        key: legacyMigrationClearedAllKey,
        iOptions: iOptions,
        aOptions: aOptions,
        lOptions: lOptions,
        webOptions: webOptions,
        mOptions: mOptions,
        wOptions: wOptions,
      );
      if (verifiedIntent != 'true') {
        throw StateError(
          'OS secure storage write verification failed for '
          '$legacyMigrationClearedAllKey',
        );
      }
    }
    for (final String rawKey in all.keys) {
      if (!rawKey.startsWith(keyPrefix)) {
        continue;
      }
      if (preserveClearedIntent && rawKey == legacyMigrationClearedAllKey) {
        continue;
      }
      await _delegate.delete(
        key: rawKey,
        iOptions: iOptions,
        aOptions: aOptions,
        lOptions: lOptions,
        webOptions: webOptions,
        mOptions: mOptions,
        wOptions: wOptions,
      );
      final String? remaining = await _delegate.read(
        key: rawKey,
        iOptions: iOptions,
        aOptions: aOptions,
        lOptions: lOptions,
        webOptions: webOptions,
        mOptions: mOptions,
        wOptions: wOptions,
      );
      if (remaining != null) {
        throw StateError(
          'OS secure storage delete verification failed for $rawKey',
        );
      }
    }
    if (preserveClearedIntent) {
      bool allLegacyDeleted = true;
      for (final String legacyKey in legacyUnscopedKeys) {
        try {
          await _delegate.delete(
            key: legacyKey,
            iOptions: iOptions,
            aOptions: aOptions,
            lOptions: lOptions,
            webOptions: webOptions,
            mOptions: mOptions,
            wOptions: wOptions,
          );
          final String? remaining = await _delegate.read(
            key: legacyKey,
            iOptions: iOptions,
            aOptions: aOptions,
            lOptions: lOptions,
            webOptions: webOptions,
            mOptions: mOptions,
            wOptions: wOptions,
          );
          if (remaining != null) {
            allLegacyDeleted = false;
          }
        } on Object {
          allLegacyDeleted = false;
        }
      }
      if (allLegacyDeleted) {
        try {
          await _delegate.write(
            key: legacyMigrationCompleteKey,
            value: 'true',
            iOptions: iOptions,
            aOptions: aOptions,
            lOptions: lOptions,
            webOptions: webOptions,
            mOptions: mOptions,
            wOptions: wOptions,
          );
          final String? verifiedComplete = await _delegate.read(
            key: legacyMigrationCompleteKey,
            iOptions: iOptions,
            aOptions: aOptions,
            lOptions: lOptions,
            webOptions: webOptions,
            mOptions: mOptions,
            wOptions: wOptions,
          );
          if (verifiedComplete == 'true') {
            await _delegate.delete(
              key: legacyMigrationClearedAllKey,
              iOptions: iOptions,
              aOptions: aOptions,
              lOptions: lOptions,
              webOptions: webOptions,
              mOptions: mOptions,
              wOptions: wOptions,
            );
          }
        } on Object {
          // Leave legacyMigrationClearedAllKey persisted for next readAll().
        }
      }
    }
    _noUnverifiedMarker = false;
  });
}

/// Result status of reading pre-upgrade unscoped WalletConnect transport key
/// buckets from macOS's legacy file-based login Keychain.
enum LegacyLoginKeychainReadStatus {
  /// Legacy buckets were read cleanly (the map may be empty when none exist).
  ok,

  /// Platform is not macOS or Data Protection Keychain is entitled, so legacy
  /// login-Keychain import does not apply.
  notApplicable,

  /// The user explicitly canceled the macOS Keychain access prompt
  /// (`errSecUserCanceled` / `-128`).
  userCanceled,

  /// macOS returned `errSecAuthFailed` (`-25293`), which is ambiguous between
  /// an ACL "Deny" button click and an authentication/passphrase failure.
  /// Callers pause automatic unlock prompts while preserving recoverable
  /// sessions for explicit user retry.
  authFailed,

  /// Reading failed due to a non-user/transient Keychain error (for example
  /// `errSecInteractionNotAllowed` / `-25308` while Keychain was locked, or a
  /// malformed/non-map bucket payload).
  transientFailure,
}

/// [FlutterSecureStorage] adapter that probes macOS Data Protection Keychain
/// (`kSecUseDataProtectionKeychain = true`) once per process and transparently
/// falls back to the scoped macOS file-based login Keychain
/// (`usesDataProtectionKeychain: false`) when `errSecMissingEntitlement`
/// (`-34018`) occurs on ad-hoc / unsigned builds.
///
/// Why an upfront per-process probe is required:
/// - On macOS ad-hoc builds, `SecItemCopyMatching` (`read`/`readAll`) with
///   `kSecUseDataProtectionKeychain = true` returns `errSecItemNotFound`
///   (`-25300`, mapped to `null`/`{}`) rather than `-34018`, whereas
///   `SecItemAdd` (`write`) fails with `-34018`. Waiting for a write failure
///   would cause cold relaunches to read `{}` from Data Protection Keychain
///   instead of reading previously saved keys from the legacy login Keychain.
/// - In `flutter_secure_storage_darwin 0.3.2`, `performDelete()` attempts a
///   synchronizable delete first, which returns `-34018` on ad-hoc macOS
///   binaries whenever the target key does not exist. In legacy login Keychain
///   mode, absent-key `-34018` delete errors are verified with a non-sync
///   `read()` and treated as idempotent no-ops only when the key is confirmed
///   absent.
///
/// On signed builds with valid `keychain-access-groups` entitlements, the
/// probe succeeds and Data Protection Keychain is used exclusively. On
/// non-macOS platforms, all calls pass straight through to the delegate with
/// zero probing.
class MacOsKeychainFallbackSecureStorage extends FlutterSecureStorage {
  /// Creates a [MacOsKeychainFallbackSecureStorage].
  ///
  /// Optional [delegate] and [isMacOsOverride] parameters exist solely for
  /// deterministic unit testing across platforms.
  MacOsKeychainFallbackSecureStorage({
    this.allowLegacyLoginKeychain = true,
    @visibleForTesting FlutterSecureStorage? delegate,
    @visibleForTesting this.isMacOsOverride,
  }) : _delegate = delegate ?? _defaultDelegate,
       super(
         aOptions: defaultAndroidOptions,
         iOptions: defaultIosOptions,
         mOptions: dataProtectionMacOsOptions,
       );

  /// Whether `-34018` (`errSecMissingEntitlement`) on macOS Data Protection
  /// Keychain should fall back to the legacy file-based `login.keychain-db`.
  ///
  /// Defaults to `false` when WalletConnect is backed by
  /// [EncryptedWalletConnectStore] so unsigned/ad-hoc macOS builds store keys
  /// directly in wallet-password-encrypted local storage without triggering
  /// macOS login Keychain CDHash ACL prompts, while signed+entitled macOS
  /// builds automatically use Apple's silent Data Protection Keychain.
  final bool allowLegacyLoginKeychain;

  /// Dedicated `kSecAttrService` name isolating Syrius WalletConnect entries
  /// from other Flutter apps in the shared macOS file-based login Keychain.
  static const String macOsServiceName = 'network.zenon.syrius.walletconnect';

  /// Probe key outside `ReownConstants.CORE_STORAGE_PREFIX` so an interrupted
  /// probe can never collide with WalletConnect store buckets.
  @visibleForTesting
  static const String dataProtectionProbeKey = 'syrius_macos_dpk_probe';

  /// Ephemeral write/read/delete probe key used by [StickyFallbackSecureStore].
  ///
  /// Treated as an internal key so OS keychain probes never read, back up, or
  /// rewrite [legacyKeyIndexKey].
  @visibleForTesting
  static const String secureStoreProbeKey =
      '${ReownConstants.CORE_STORAGE_PREFIX}secure_store_probe';

  /// Key-name index (JSON list) stored as a regular item in the scoped macOS
  /// file-based login Keychain outside `ReownConstants.CORE_STORAGE_PREFIX`.
  ///
  /// Required because macOS rejects `SecItemCopyMatching` queries that combine
  /// `kSecMatchLimitAll` with `kSecReturnData = true` on file-based keychains
  /// (`errSecParam` / `-50`), which `flutter_secure_storage_darwin 0.3.2`
  /// triggers unconditionally in `readAll()`. Maintaining a write-ahead index
  /// lets `readAll()` fall back to per-key `read()` calls when `-50` occurs.
  @visibleForTesting
  static const String legacyKeyIndexKey = 'syrius_macos_legacy_key_index';

  /// Prefix for temporary crash-recovery backup entries written before a
  /// `-25299` (`errSecDuplicateItem`) delete-and-readd overwrite on older
  /// macOS versions. Always outside `ReownConstants.CORE_STORAGE_PREFIX`.
  @visibleForTesting
  static const String legacyBackupKeyPrefix = 'syrius_macos_legacy_backup_';

  /// Default Android secure storage options.
  static const AndroidOptions defaultAndroidOptions = AndroidOptions(
    resetOnError: false,
  );

  /// Default iOS secure storage options.
  static const IOSOptions defaultIosOptions = IOSOptions(
    accessibility: KeychainAccessibility.first_unlock_this_device,
  );

  /// Preferred macOS Keychain options using Apple's Data Protection Keychain.
  ///
  /// Retains [MacOsOptions.defaultOptions] (`flutter_secure_storage_service`,
  /// `KeychainAccessibility.unlocked`, `usesDataProtectionKeychain: true`) so
  /// existing entitled/signed macOS upgrades keep reading their previously
  /// stored Data Protection Keychain entries without namespace drift.
  static const MacOsOptions dataProtectionMacOsOptions =
      MacOsOptions.defaultOptions;

  /// Legacy macOS file-based login Keychain options used on ad-hoc / unsigned
  /// builds when Data Protection Keychain raises `-34018`.
  ///
  /// Tradeoff for ad-hoc builds: restarts of the identical binary access items
  /// silently (same CDHash), while rebuilding or upgrading between unsigned
  /// binaries triggers one standard macOS Keychain ACL prompt (`Always Allow`).
  static const MacOsOptions legacyLoginMacOsOptions = MacOsOptions(
    accountName: macOsServiceName,
    accessibility: KeychainAccessibility.first_unlock_this_device,
    usesDataProtectionKeychain: false,
  );

  static const FlutterSecureStorage _defaultDelegate = FlutterSecureStorage(
    aOptions: defaultAndroidOptions,
    iOptions: defaultIosOptions,
  );

  static final RegExp _errSecMissingEntitlementStatusPattern = RegExp(
    r'(?:^|[^0-9])-34018(?:[^0-9]|$)',
  );

  static final RegExp _errSecDuplicateItemStatusPattern = RegExp(
    r'(?:^|[^0-9])-25299(?:[^0-9]|$)',
  );

  static final RegExp _errSecParamStatusPattern = RegExp(
    r'(?:^|[^0-9])-50(?:[^0-9]|$)',
  );

  static final RegExp _errSecUserCanceledStatusPattern = RegExp(
    r'(?:^|[^0-9])-128(?:[^0-9]|$)',
  );

  final Logger _logger = Logger('MacOsKeychainFallbackSecureStorage');
  final FlutterSecureStorage _delegate;

  /// Optional test override forcing macOS or non-macOS behavior regardless of
  /// host platform.
  @visibleForTesting
  final bool? isMacOsOverride;
  _MacOsKeychainMode _mode = _MacOsKeychainMode.unresolved;
  PlatformException? _cachedMissingEntitlementError;
  Future<_MacOsKeychainMode>? _modeResolution;
  Future<void> _legacyIndexQueue = Future<void>.value();
  final Map<String, Set<String>> _cachedLegacyIndexes = <String, Set<String>>{};

  bool get _isMacOs =>
      isMacOsOverride ??
      (!kIsWeb && defaultTargetPlatform == TargetPlatform.macOS);

  /// Whether this storage adapter targets macOS (or a macOS test override).
  bool get isMacOs => _isMacOs;

  /// Whether macOS operations have resolved to the legacy login Keychain tier.
  @visibleForTesting
  bool get isUsingLegacyLoginKeychain =>
      _mode == _MacOsKeychainMode.legacyLogin;

  /// Whether macOS operations have resolved to the Data Protection Keychain.
  bool get isUsingDataProtectionKeychain =>
      _mode == _MacOsKeychainMode.dataProtection;

  /// Whether macOS Data Protection Keychain was unentitled (`-34018`) and
  /// legacy login Keychain fallback was disabled in favor of encrypted local
  /// storage.
  @visibleForTesting
  bool get isMacOsDataProtectionUnavailable =>
      _mode == _MacOsKeychainMode.unavailable;

  /// One-time upgrade helper for unsigned macOS builds: when Data Protection
  /// Keychain is unentitled (`-34018`), reads any pre-upgrade unscoped
  /// WalletConnect transport key buckets (`0.3//keychain`, `keychain`) from
  /// the scoped file-based macOS login Keychain so they can be migrated into
  /// [EncryptedWalletConnectStore] without stranding active sessions or
  /// triggering routine login-Keychain prompts on subsequent unlocks.
  ///
  /// Distinguishes explicit user cancellation
  /// ([LegacyLoginKeychainReadStatus.userCanceled]), ambiguous authorization/
  /// authentication failure ([LegacyLoginKeychainReadStatus.authFailed]),
  /// transient Keychain or malformed-bucket errors
  /// ([LegacyLoginKeychainReadStatus.transientFailure]), and non-applicable
  /// environments ([LegacyLoginKeychainReadStatus.notApplicable]).
  Future<
    ({
      LegacyLoginKeychainReadStatus status,
      Map<String, Map<String, dynamic>> buckets,
    })
  >
  readLegacyLoginKeychainWalletConnectBucketsWithStatus() async {
    if (!_isMacOs) {
      return (
        status: LegacyLoginKeychainReadStatus.notApplicable,
        buckets: const <String, Map<String, dynamic>>{},
      );
    }
    bool dpkUnavailable = false;
    try {
      final _MacOsKeychainMode mode = await _resolveMacOsMode();
      if (mode == _MacOsKeychainMode.dataProtection) {
        return (
          status: LegacyLoginKeychainReadStatus.notApplicable,
          buckets: const <String, Map<String, dynamic>>{},
        );
      }
      dpkUnavailable =
          mode == _MacOsKeychainMode.unavailable ||
          mode == _MacOsKeychainMode.legacyLogin;
    } on Object catch (error) {
      dpkUnavailable = isMissingEntitlementError(error);
    }
    if (!dpkUnavailable) {
      return (
        status: LegacyLoginKeychainReadStatus.notApplicable,
        buckets: const <String, Map<String, dynamic>>{},
      );
    }
    const List<String> legacyKeys = <String>[
      '${ReownConstants.CORE_STORAGE_PREFIX}0.3//keychain',
      '${ReownConstants.CORE_STORAGE_PREFIX}keychain',
    ];
    final Map<String, Map<String, dynamic>> found =
        <String, Map<String, dynamic>>{};
    for (final String key in legacyKeys) {
      try {
        final String? raw = await _readLegacyValueWithBackupRecovery(
          key: key,
          effectiveMOptions: legacyLoginMacOsOptions,
        );
        if (raw == null) {
          continue;
        }
        final Object? decoded = jsonDecode(raw);
        if (decoded is! Map<String, dynamic>) {
          throw const FormatException(
            'Legacy macOS login Keychain WalletConnect bucket is not a JSON '
            'object',
          );
        }
        if (decoded.isNotEmpty) {
          found[key] = decoded;
        }
      } on Object catch (error) {
        _logger.warning(
          'One-time legacy macOS login Keychain read failed for $key '
          '(${error.runtimeType})',
        );
        final LegacyLoginKeychainReadStatus status;
        if (isUserCanceledError(error)) {
          status = LegacyLoginKeychainReadStatus.userCanceled;
        } else if (isAuthFailedError(error)) {
          status = LegacyLoginKeychainReadStatus.authFailed;
        } else {
          status = LegacyLoginKeychainReadStatus.transientFailure;
        }
        return (
          status: status,
          buckets: const <String, Map<String, dynamic>>{},
        );
      }
    }
    return (status: LegacyLoginKeychainReadStatus.ok, buckets: found);
  }

  /// Convenience wrapper around
  /// [readLegacyLoginKeychainWalletConnectBucketsWithStatus] returning `null`
  /// whenever the status is not [LegacyLoginKeychainReadStatus.ok].
  Future<Map<String, Map<String, dynamic>>?>
  readLegacyLoginKeychainWalletConnectBuckets() async {
    final ({
      LegacyLoginKeychainReadStatus status,
      Map<String, Map<String, dynamic>> buckets,
    })
    result = await readLegacyLoginKeychainWalletConnectBucketsWithStatus();
    return result.status == LegacyLoginKeychainReadStatus.ok
        ? result.buckets
        : null;
  }

  /// Removes migrated pre-upgrade WalletConnect transport key buckets from the
  /// scoped file-based macOS login Keychain after they have been durably
  /// imported and verified in [EncryptedWalletConnectStore].
  ///
  /// Returns `true` when every requested key was removed without error.
  Future<bool> deleteLegacyLoginKeychainWalletConnectBuckets(
    Iterable<String> keys,
  ) async {
    if (!_isMacOs) {
      return true;
    }
    bool allDeleted = true;
    for (final String key in keys) {
      try {
        await _deleteLegacyEntryWithBackup(
          key: key,
          effectiveMOptions: legacyLoginMacOsOptions,
        );
        final String? remainingPrimary = await _delegate.read(
          key: key,
          mOptions: legacyLoginMacOsOptions,
        );
        final String? remainingBackup = !key.startsWith(legacyBackupKeyPrefix)
            ? await _delegate.read(
                key: _backupKeyFor(key),
                mOptions: legacyLoginMacOsOptions,
              )
            : null;
        if (remainingPrimary != null || remainingBackup != null) {
          allDeleted = false;
          _logger.warning(
            'Legacy macOS login Keychain delete verification failed for $key',
          );
        }
      } on Object catch (error) {
        allDeleted = false;
        _logger.warning(
          'Best-effort cleanup of migrated legacy macOS login Keychain key '
          '$key failed (${error.runtimeType})',
        );
      }
    }
    return allDeleted;
  }

  /// Purges all WalletConnect entries stored in the scoped macOS file-based
  /// `login.keychain-db` tier (`network.zenon.syrius.walletconnect`) —
  /// including pre-upgrade unscoped keys (`0.3//keychain`, `keychain`), any
  /// keys tracked in [legacyKeyIndexKey], their durable overwrite backups,
  /// and internal probe/index keys — and verifies that every deleted key reads
  /// back as `null`.
  ///
  /// No-op on non-macOS platforms. Throws on any OS Keychain access error
  /// (such as `-25308` or `-128`) or read-back verification failure so callers
  /// retain pending purge state for retry instead of reporting false erasure.
  Future<void> purgeLegacyLoginKeychainWalletConnectEntries() async {
    if (!_isMacOs) {
      return;
    }
    await _synchronizedLegacyIndex(() async {
      const List<String> knownKeys = <String>[
        '${ReownConstants.CORE_STORAGE_PREFIX}0.3//keychain',
        '${ReownConstants.CORE_STORAGE_PREFIX}keychain',
        secureStoreProbeKey,
      ];
      final Set<String> candidateKeys = <String>{...knownKeys};
      final Set<String> extraRawKeysToDelete = <String>{};
      bool discoveredViaReadAll = false;
      try {
        final Map<String, String> all = await _delegate.readAll(
          mOptions: legacyLoginMacOsOptions,
        );
        discoveredViaReadAll = true;
        for (final String rawKey in all.keys) {
          if (rawKey.startsWith(legacyBackupKeyPrefix)) {
            final String target = rawKey.substring(
              legacyBackupKeyPrefix.length,
            );
            if (target.isEmpty) {
              extraRawKeysToDelete.add(rawKey);
            } else {
              candidateKeys.add(target);
            }
          } else if (rawKey == legacyKeyIndexKey ||
              rawKey == secureStoreProbeKey ||
              rawKey.startsWith('wc_wallet_') ||
              rawKey.startsWith(ReownConstants.CORE_STORAGE_PREFIX)) {
            candidateKeys.add(rawKey);
          }
        }
      } on Object catch (error) {
        if (!isInvalidParameterError(error)) {
          rethrow;
        }
      }
      bool sawAnyIndexCopy = false;
      bool parsedAtLeastOneValidIndex = false;
      if (!discoveredViaReadAll) {
        final String? rawIndex = await _delegate.read(
          key: legacyKeyIndexKey,
          mOptions: legacyLoginMacOsOptions,
        );
        final String? rawIndexBackup = await _delegate.read(
          key: _backupKeyFor(legacyKeyIndexKey),
          mOptions: legacyLoginMacOsOptions,
        );
        sawAnyIndexCopy =
            (rawIndex != null && rawIndex.isNotEmpty) ||
            (rawIndexBackup != null && rawIndexBackup.isNotEmpty);

        bool parseIndexCopy(String? raw) {
          if (raw == null || raw.isEmpty) {
            return false;
          }
          try {
            final Object? decoded = jsonDecode(raw);
            if (decoded is! List<dynamic>) {
              return false;
            }
            final List<String> parsed = <String>[];
            for (final Object? item in decoded) {
              if (item is! String || item.isEmpty) {
                return false;
              }
              if (item.startsWith('wc_wallet_') ||
                  item.startsWith(ReownConstants.CORE_STORAGE_PREFIX) ||
                  item == secureStoreProbeKey) {
                parsed.add(item);
              }
            }
            candidateKeys.addAll(parsed);
            return true;
          } on Object {
            return false;
          }
        }

        final bool primaryValid = parseIndexCopy(rawIndex);
        final bool backupValid = parseIndexCopy(rawIndexBackup);
        parsedAtLeastOneValidIndex = primaryValid || backupValid;
      }
      // Delete legacyKeyIndexKey only LAST after every discovered target is
      // verified erased so a mid-purge failure or malformed index never
      // destroys the target list before cleanup finishes.
      candidateKeys.remove(legacyKeyIndexKey);

      for (final String rawKey in extraRawKeysToDelete) {
        await _deleteRawLegacyGuarded(
          key: rawKey,
          effectiveMOptions: legacyLoginMacOsOptions,
        );
        final String? remaining = await _delegate.read(
          key: rawKey,
          mOptions: legacyLoginMacOsOptions,
        );
        if (remaining != null) {
          throw StateError(
            'macOS legacy login Keychain delete verification failed for '
            '$rawKey',
          );
        }
      }

      Future<void> deleteAndVerifyEntry(String key) async {
        final String backupKey = _backupKeyFor(key);
        final String? existingPrimary = await _delegate.read(
          key: key,
          mOptions: legacyLoginMacOsOptions,
        );
        final String? existingBackup = await _delegate.read(
          key: backupKey,
          mOptions: legacyLoginMacOsOptions,
        );
        if (existingPrimary == null && existingBackup == null) {
          return;
        }
        await _deleteLegacyEntryWithBackup(
          key: key,
          effectiveMOptions: legacyLoginMacOsOptions,
        );
        final String? remainingPrimary = await _delegate.read(
          key: key,
          mOptions: legacyLoginMacOsOptions,
        );
        final String? remainingBackup = await _delegate.read(
          key: backupKey,
          mOptions: legacyLoginMacOsOptions,
        );
        if (remainingPrimary != null || remainingBackup != null) {
          throw StateError(
            'macOS legacy login Keychain delete verification failed for $key',
          );
        }
      }

      for (final String key in candidateKeys) {
        await deleteAndVerifyEntry(key);
      }
      if (!discoveredViaReadAll &&
          sawAnyIndexCopy &&
          !parsedAtLeastOneValidIndex) {
        throw const FormatException(
          'Malformed macOS legacy login Keychain key index; retaining index '
          'records and keeping purge pending',
        );
      }
      await deleteAndVerifyEntry(legacyKeyIndexKey);
      _cachedLegacyIndexes[_legacyIndexScopeKey(legacyLoginMacOsOptions)] =
          <String>{};
    });
  }

  static final RegExp _errSecAuthFailedStatusPattern = RegExp(
    r'(?:^|[^0-9-])(?:-25293)(?:$|[^0-9])',
  );

  /// Returns `true` when [error] represents Apple's `errSecAuthFailed`
  /// (`OSStatus -25293`), which macOS emits both for ACL denial and for
  /// authentication failures.
  static bool isAuthFailedError(Object error) {
    if (error is! PlatformException) {
      return false;
    }
    final Object? details = error.details;
    if (details is num && details.toInt() == -25293) {
      return true;
    }
    final String normalizedCode = error.code.trim().toLowerCase();
    if (normalizedCode == '-25293' || normalizedCode == 'errsecauthfailed') {
      return true;
    }
    final String combined =
        '${error.code} ${error.message ?? ''} ${details ?? ''}'.toLowerCase();
    return _errSecAuthFailedStatusPattern.hasMatch(combined) ||
        combined.contains('errsecauthfailed');
  }

  /// Returns `true` when [error] represents user cancellation of an OS
  /// authentication / Keychain prompt (`errSecUserCanceled` / `OSStatus -128`).
  static bool isUserCanceledError(Object error) {
    if (error is! PlatformException) {
      return false;
    }
    final Object? details = error.details;
    if (details is num && details.toInt() == -128) {
      return true;
    }
    final String normalizedCode = error.code.trim().toLowerCase();
    if (normalizedCode == '-128' || normalizedCode == 'errsecusercanceled') {
      return true;
    }
    final String combined =
        '${error.code} ${error.message ?? ''} ${details ?? ''}'.toLowerCase();
    return _errSecUserCanceledStatusPattern.hasMatch(combined) ||
        combined.contains('errsecusercanceled') ||
        combined.contains('user canceled');
  }

  /// Returns `true` when [error] represents Apple's `errSecMissingEntitlement`
  /// (`OSStatus -34018`).
  static bool isMissingEntitlementError(Object error) {
    if (error is! PlatformException) {
      return false;
    }
    final Object? details = error.details;
    if (details is num && details.toInt() == -34018) {
      return true;
    }
    final String normalizedCode = error.code.trim().toLowerCase();
    if (normalizedCode == '-34018' ||
        normalizedCode == 'errsecmissingentitlement') {
      return true;
    }
    final String combined =
        '${error.code} ${error.message ?? ''} ${details ?? ''}'.toLowerCase();
    return _errSecMissingEntitlementStatusPattern.hasMatch(combined) ||
        combined.contains('errsecmissingentitlement') ||
        combined.contains('required entitlement');
  }

  /// Returns `true` when [error] represents Apple's `errSecDuplicateItem`
  /// (`OSStatus -25299`).
  static bool isDuplicateItemError(Object error) {
    if (error is! PlatformException) {
      return false;
    }
    final Object? details = error.details;
    if (details is num && details.toInt() == -25299) {
      return true;
    }
    final String normalizedCode = error.code.trim().toLowerCase();
    if (normalizedCode == '-25299' || normalizedCode == 'errsecduplicateitem') {
      return true;
    }
    final String combined =
        '${error.code} ${error.message ?? ''} ${details ?? ''}'.toLowerCase();
    return _errSecDuplicateItemStatusPattern.hasMatch(combined) ||
        combined.contains('errsecduplicateitem');
  }

  /// Returns `true` when [error] represents Apple's `errSecParam`
  /// (`OSStatus -50`).
  static bool isInvalidParameterError(Object error) {
    if (error is! PlatformException) {
      return false;
    }
    final Object? details = error.details;
    if (details is num && details.toInt() == -50) {
      return true;
    }
    final String normalizedCode = error.code.trim().toLowerCase();
    if (normalizedCode == '-50' || normalizedCode == 'errsecparam') {
      return true;
    }
    final String combined =
        '${error.code} ${error.message ?? ''} ${details ?? ''}'.toLowerCase();
    return _errSecParamStatusPattern.hasMatch(combined) ||
        combined.contains('errsecparam');
  }

  Future<T> _synchronizedLegacyIndex<T>(Future<T> Function() action) {
    final Completer<T> completer = Completer<T>();
    _legacyIndexQueue = _legacyIndexQueue.then((_) async {
      try {
        completer.complete(await action());
      } on Object catch (e, s) {
        completer.completeError(e, s);
      }
    });
    return completer.future;
  }

  bool _isInternalKey(String key) =>
      key == legacyKeyIndexKey ||
      key == dataProtectionProbeKey ||
      key == secureStoreProbeKey ||
      key.startsWith(legacyBackupKeyPrefix);

  bool _isEphemeralProbeKey(String key) =>
      key == secureStoreProbeKey || key == dataProtectionProbeKey;

  String _backupKeyFor(String key) => '$legacyBackupKeyPrefix$key';

  Map<String, String> _stripInternalKeys(Map<String, String> source) {
    final Map<String, String> filtered = <String, String>{};
    for (final MapEntry<String, String> entry in source.entries) {
      if (!_isInternalKey(entry.key)) {
        filtered[entry.key] = entry.value;
      }
    }
    return filtered;
  }

  String _legacyIndexScopeKey(AppleOptions? effectiveMOptions) {
    final String service =
        effectiveMOptions?.accountName ?? AppleOptions.defaultAccountName;
    final String group = effectiveMOptions?.groupId ?? '';
    final String accessibility = effectiveMOptions?.accessibility?.name ?? '';
    final bool sync = effectiveMOptions?.synchronizable ?? false;
    final bool dpk =
        effectiveMOptions is! MacOsOptions ||
        effectiveMOptions.usesDataProtectionKeychain;
    return '$service\u0000$group\u0000$accessibility\u0000$sync\u0000$dpk';
  }

  Future<String?> _readLegacyValueWithBackupRecovery({
    required String key,
    required AppleOptions? effectiveMOptions,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    WindowsOptions? wOptions,
  }) async {
    final String? primary = await _delegate.read(
      key: key,
      iOptions: iOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      mOptions: effectiveMOptions,
      wOptions: wOptions,
    );
    if (primary != null ||
        !_isLegacyLoginTarget(effectiveMOptions) ||
        key.startsWith(legacyBackupKeyPrefix) ||
        _isEphemeralProbeKey(key)) {
      return primary;
    }
    final String backupKey = _backupKeyFor(key);
    final String? backup = await _delegate.read(
      key: backupKey,
      iOptions: iOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      mOptions: effectiveMOptions,
      wOptions: wOptions,
    );
    if (backup == null) {
      return null;
    }
    // Best-effort restore of primary entry from durable backup. Only delete
    // the backup once primary restoration is verified on read-back.
    try {
      await _delegate.write(
        key: key,
        value: backup,
        iOptions: iOptions,
        aOptions: aOptions,
        lOptions: lOptions,
        webOptions: webOptions,
        mOptions: effectiveMOptions,
        wOptions: wOptions,
      );
      final String? verified = await _delegate.read(
        key: key,
        iOptions: iOptions,
        aOptions: aOptions,
        lOptions: lOptions,
        webOptions: webOptions,
        mOptions: effectiveMOptions,
        wOptions: wOptions,
      );
      if (verified == backup) {
        await _deleteRawLegacyGuarded(
          key: backupKey,
          iOptions: iOptions,
          aOptions: aOptions,
          lOptions: lOptions,
          webOptions: webOptions,
          effectiveMOptions: effectiveMOptions,
          wOptions: wOptions,
        );
      }
    } on Object {
      // Keep the durable backup intact so future reads continue recovering.
    }
    return backup;
  }

  Future<void> _deleteRawLegacyGuarded({
    required String key,
    required AppleOptions? effectiveMOptions,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    WindowsOptions? wOptions,
  }) async {
    try {
      await _delegate.delete(
        key: key,
        iOptions: iOptions,
        aOptions: aOptions,
        lOptions: lOptions,
        webOptions: webOptions,
        mOptions: effectiveMOptions,
        wOptions: wOptions,
      );
    } on Object catch (error) {
      if (_isLegacyLoginTarget(effectiveMOptions) &&
          isMissingEntitlementError(error)) {
        final String? remaining = await _delegate.read(
          key: key,
          iOptions: iOptions,
          aOptions: aOptions,
          lOptions: lOptions,
          webOptions: webOptions,
          mOptions: effectiveMOptions,
          wOptions: wOptions,
        );
        if (remaining == null) {
          return;
        }
      }
      rethrow;
    }
  }

  Future<void> _deleteLegacyEntryWithBackup({
    required String key,
    required AppleOptions? effectiveMOptions,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    WindowsOptions? wOptions,
  }) async {
    if (_isLegacyLoginTarget(effectiveMOptions) &&
        !key.startsWith(legacyBackupKeyPrefix)) {
      // Delete any stale recovery backup BEFORE deleting the primary entry so
      // a deliberately deleted key can never resurrect from an old backup.
      await _deleteRawLegacyGuarded(
        key: _backupKeyFor(key),
        iOptions: iOptions,
        aOptions: aOptions,
        lOptions: lOptions,
        webOptions: webOptions,
        effectiveMOptions: effectiveMOptions,
        wOptions: wOptions,
      );
    }
    await _deleteRawLegacyGuarded(
      key: key,
      iOptions: iOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      effectiveMOptions: effectiveMOptions,
      wOptions: wOptions,
    );
  }

  Future<void> _writeRawLegacyWithDuplicateRetry({
    required String key,
    required String value,
    required AppleOptions? effectiveMOptions,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    WindowsOptions? wOptions,
  }) async {
    // On the macOS file-based login Keychain, flutter_secure_storage_darwin
    // updates existing items by attempting SecItemUpdate and, on failure,
    // deleting the existing item (ignoring the delete result) before calling
    // SecItemAdd. That means ANY failed overwrite — whether -25299 or another
    // OSStatus after native delete succeeds — could lose the committed value.
    // Persist and read-back verify a durable backup BEFORE touching the primary
    // entry on every legacy overwrite so the prior value stays recoverable.
    String? previousValue;
    String? backupKey;
    final bool isEphemeralProbeKey = _isEphemeralProbeKey(key);
    if (_isLegacyLoginTarget(effectiveMOptions) &&
        !key.startsWith(legacyBackupKeyPrefix) &&
        !isEphemeralProbeKey) {
      final String candidateBackupKey = _backupKeyFor(key);
      final String? primary = await _delegate.read(
        key: key,
        iOptions: iOptions,
        aOptions: aOptions,
        lOptions: lOptions,
        webOptions: webOptions,
        mOptions: effectiveMOptions,
        wOptions: wOptions,
      );
      if (primary != null) {
        previousValue = primary;
        backupKey = candidateBackupKey;
        final String? existingBackup = await _delegate.read(
          key: candidateBackupKey,
          iOptions: iOptions,
          aOptions: aOptions,
          lOptions: lOptions,
          webOptions: webOptions,
          mOptions: effectiveMOptions,
          wOptions: wOptions,
        );
        if (existingBackup != primary) {
          // Primary is still committed; replace any stale backup and verify.
          await _deleteRawLegacyGuarded(
            key: candidateBackupKey,
            iOptions: iOptions,
            aOptions: aOptions,
            lOptions: lOptions,
            webOptions: webOptions,
            effectiveMOptions: effectiveMOptions,
            wOptions: wOptions,
          );
          await _delegate.write(
            key: candidateBackupKey,
            value: primary,
            iOptions: iOptions,
            aOptions: aOptions,
            lOptions: lOptions,
            webOptions: webOptions,
            mOptions: effectiveMOptions,
            wOptions: wOptions,
          );
          final String? verifiedBackup = await _delegate.read(
            key: candidateBackupKey,
            iOptions: iOptions,
            aOptions: aOptions,
            lOptions: lOptions,
            webOptions: webOptions,
            mOptions: effectiveMOptions,
            wOptions: wOptions,
          );
          if (verifiedBackup != primary) {
            throw StateError(
              'Failed verifying durable macOS Keychain backup before overwrite',
            );
          }
        }
      } else {
        // Primary is absent; if a durable backup from a prior failed overwrite
        // already exists, preserve it untouched until the new write commits.
        final String? existingBackup = await _delegate.read(
          key: candidateBackupKey,
          iOptions: iOptions,
          aOptions: aOptions,
          lOptions: lOptions,
          webOptions: webOptions,
          mOptions: effectiveMOptions,
          wOptions: wOptions,
        );
        if (existingBackup != null) {
          previousValue = existingBackup;
          backupKey = candidateBackupKey;
        }
      }
    }

    Future<void> restorePrevious() async {
      final String? resolvedBackupKey = backupKey;
      final String? resolvedPreviousValue = previousValue;
      if (resolvedBackupKey == null || resolvedPreviousValue == null) {
        return;
      }
      // Restore the committed prior value into the primary slot if possible;
      // if restoration also fails, keep the durable backup intact so future
      // reads and fresh adapters recover the prior committed value.
      try {
        await _delegate.write(
          key: key,
          value: resolvedPreviousValue,
          iOptions: iOptions,
          aOptions: aOptions,
          lOptions: lOptions,
          webOptions: webOptions,
          mOptions: effectiveMOptions,
          wOptions: wOptions,
        );
        final String? restored = await _delegate.read(
          key: key,
          iOptions: iOptions,
          aOptions: aOptions,
          lOptions: lOptions,
          webOptions: webOptions,
          mOptions: effectiveMOptions,
          wOptions: wOptions,
        );
        if (restored == resolvedPreviousValue) {
          await _deleteRawLegacyGuarded(
            key: resolvedBackupKey,
            iOptions: iOptions,
            aOptions: aOptions,
            lOptions: lOptions,
            webOptions: webOptions,
            effectiveMOptions: effectiveMOptions,
            wOptions: wOptions,
          );
        }
      } on Object {
        // Leave backupKey persisted for recovery on subsequent reads.
      }
    }

    try {
      await _delegate.write(
        key: key,
        value: value,
        iOptions: iOptions,
        aOptions: aOptions,
        lOptions: lOptions,
        webOptions: webOptions,
        mOptions: effectiveMOptions,
        wOptions: wOptions,
      );
    } on Object catch (error) {
      if (isEphemeralProbeKey &&
          _isLegacyLoginTarget(effectiveMOptions) &&
          isDuplicateItemError(error)) {
        await _deleteRawLegacyGuarded(
          key: key,
          iOptions: iOptions,
          aOptions: aOptions,
          lOptions: lOptions,
          webOptions: webOptions,
          effectiveMOptions: effectiveMOptions,
          wOptions: wOptions,
        );
        await _delegate.write(
          key: key,
          value: value,
          iOptions: iOptions,
          aOptions: aOptions,
          lOptions: lOptions,
          webOptions: webOptions,
          mOptions: effectiveMOptions,
          wOptions: wOptions,
        );
        return;
      }
      if (backupKey == null || previousValue == null) {
        rethrow;
      }
      if (isDuplicateItemError(error)) {
        await _deleteRawLegacyGuarded(
          key: key,
          iOptions: iOptions,
          aOptions: aOptions,
          lOptions: lOptions,
          webOptions: webOptions,
          effectiveMOptions: effectiveMOptions,
          wOptions: wOptions,
        );
        try {
          await _delegate.write(
            key: key,
            value: value,
            iOptions: iOptions,
            aOptions: aOptions,
            lOptions: lOptions,
            webOptions: webOptions,
            mOptions: effectiveMOptions,
            wOptions: wOptions,
          );
        } on Object {
          await restorePrevious();
          rethrow;
        }
      } else {
        // Native write failed with a non-duplicate error; if the native layer
        // deleted the primary entry before failing add, restore from backup
        // (leaving the durable backup intact if restore also fails).
        try {
          final String? current = await _delegate.read(
            key: key,
            iOptions: iOptions,
            aOptions: aOptions,
            lOptions: lOptions,
            webOptions: webOptions,
            mOptions: effectiveMOptions,
            wOptions: wOptions,
          );
          if (current == null) {
            await restorePrevious();
          } else if (current == previousValue) {
            await _deleteRawLegacyGuarded(
              key: backupKey,
              iOptions: iOptions,
              aOptions: aOptions,
              lOptions: lOptions,
              webOptions: webOptions,
              effectiveMOptions: effectiveMOptions,
              wOptions: wOptions,
            );
          }
        } on Object {
          // Leave backupKey persisted so subsequent reads can recover.
        }
        rethrow;
      }
    }

    // New value is committed; best-effort cleanup of recovery backup.
    if (backupKey != null) {
      try {
        await _deleteRawLegacyGuarded(
          key: backupKey,
          iOptions: iOptions,
          aOptions: aOptions,
          lOptions: lOptions,
          webOptions: webOptions,
          effectiveMOptions: effectiveMOptions,
          wOptions: wOptions,
        );
      } on Object {
        // Primary holds the new value; stale backup is ignored while primary
        // is present and cleared on next overwrite or delete.
      }
    }
  }

  Future<Set<String>> _loadLegacyIndexLocked({
    required AppleOptions? effectiveMOptions,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    WindowsOptions? wOptions,
  }) async {
    final String scopeKey = _legacyIndexScopeKey(effectiveMOptions);
    final Set<String>? cached = _cachedLegacyIndexes[scopeKey];
    if (cached != null) {
      return Set<String>.from(cached);
    }
    final String? raw = await _readLegacyValueWithBackupRecovery(
      key: legacyKeyIndexKey,
      iOptions: iOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      effectiveMOptions: effectiveMOptions,
      wOptions: wOptions,
    );
    if (raw == null || raw.isEmpty) {
      final Set<String> empty = <String>{};
      _cachedLegacyIndexes[scopeKey] = empty;
      return Set<String>.from(empty);
    }
    final dynamic decoded = jsonDecode(raw);
    if (decoded is! List<dynamic>) {
      throw const FormatException(
        'Malformed macOS legacy Keychain key index (expected JSON list)',
      );
    }
    final Set<String> keys = <String>{};
    for (final Object? item in decoded) {
      if (item is! String || item.isEmpty) {
        throw const FormatException(
          'Malformed macOS legacy Keychain key index entry',
        );
      }
      if (!_isInternalKey(item)) {
        keys.add(item);
      }
    }
    _cachedLegacyIndexes[scopeKey] = Set<String>.from(keys);
    return keys;
  }

  Future<void> _persistLegacyIndexLocked({
    required Set<String> keys,
    required AppleOptions? effectiveMOptions,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    WindowsOptions? wOptions,
  }) async {
    final String scopeKey = _legacyIndexScopeKey(effectiveMOptions);
    final List<String> sorted =
        keys.where((String k) => !_isInternalKey(k)).toList()..sort();
    await _writeRawLegacyWithDuplicateRetry(
      key: legacyKeyIndexKey,
      value: jsonEncode(sorted),
      iOptions: iOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      effectiveMOptions: effectiveMOptions,
      wOptions: wOptions,
    );
    _cachedLegacyIndexes[scopeKey] = Set<String>.from(sorted);
  }

  Future<Map<String, String>> _readAllLegacyLocked({
    required AppleOptions? effectiveMOptions,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    WindowsOptions? wOptions,
  }) async {
    try {
      final Map<String, String> all = await _delegate.readAll(
        iOptions: iOptions,
        aOptions: aOptions,
        lOptions: lOptions,
        webOptions: webOptions,
        mOptions: effectiveMOptions,
        wOptions: wOptions,
      );
      final Map<String, String> entries = _stripInternalKeys(all);
      for (final MapEntry<String, String> entry in all.entries) {
        if (!entry.key.startsWith(legacyBackupKeyPrefix)) {
          continue;
        }
        final String targetKey = entry.key.substring(
          legacyBackupKeyPrefix.length,
        );
        if (targetKey.isEmpty ||
            _isInternalKey(targetKey) ||
            entries.containsKey(targetKey)) {
          continue;
        }
        final String? recovered = await _readLegacyValueWithBackupRecovery(
          key: targetKey,
          iOptions: iOptions,
          aOptions: aOptions,
          lOptions: lOptions,
          webOptions: webOptions,
          effectiveMOptions: effectiveMOptions,
          wOptions: wOptions,
        );
        if (recovered != null) {
          entries[targetKey] = recovered;
        }
      }
      return entries;
    } on Object catch (error) {
      if (!isInvalidParameterError(error)) {
        rethrow;
      }
      final Set<String> indexedKeys = await _loadLegacyIndexLocked(
        iOptions: iOptions,
        aOptions: aOptions,
        lOptions: lOptions,
        webOptions: webOptions,
        effectiveMOptions: effectiveMOptions,
        wOptions: wOptions,
      );
      final Map<String, String> entries = <String, String>{};
      for (final String key in indexedKeys) {
        if (_isInternalKey(key)) {
          continue;
        }
        final String? value = await _readLegacyValueWithBackupRecovery(
          key: key,
          iOptions: iOptions,
          aOptions: aOptions,
          lOptions: lOptions,
          webOptions: webOptions,
          effectiveMOptions: effectiveMOptions,
          wOptions: wOptions,
        );
        if (value != null) {
          entries[key] = value;
        }
      }
      return entries;
    }
  }

  Future<_MacOsKeychainMode> _resolveMacOsMode() {
    if (_mode == _MacOsKeychainMode.unavailable) {
      return Future<_MacOsKeychainMode>.error(
        _cachedMissingEntitlementError ??
            PlatformException(
              code: 'Unexpected security result code',
              message:
                  "Code: -34018, Message: A required entitlement isn't "
                  'present.',
              details: -34018,
            ),
      );
    }
    if (_mode != _MacOsKeychainMode.unresolved) {
      return Future<_MacOsKeychainMode>.value(_mode);
    }
    final Future<_MacOsKeychainMode>? inFlight = _modeResolution;
    if (inFlight != null) {
      return inFlight;
    }
    final Future<_MacOsKeychainMode> probe = _probeMacOsKeychainMode()
        .whenComplete(() {
          _modeResolution = null;
        });
    _modeResolution = probe;
    return probe;
  }

  Future<_MacOsKeychainMode> _probeMacOsKeychainMode() async {
    const String probeValue = 'ok';
    try {
      await _delegate.write(
        key: dataProtectionProbeKey,
        value: probeValue,
        mOptions: dataProtectionMacOsOptions,
      );
      final String? readBack = await _delegate.read(
        key: dataProtectionProbeKey,
        mOptions: dataProtectionMacOsOptions,
      );
      try {
        await _delegate.delete(
          key: dataProtectionProbeKey,
          mOptions: dataProtectionMacOsOptions,
        );
      } on Object {
        // Best-effort cleanup of probe key.
      }
      if (readBack != probeValue) {
        throw StateError(
          'macOS Data Protection Keychain probe read-back verification failed',
        );
      }
      return _mode = _MacOsKeychainMode.dataProtection;
    } on Object catch (error) {
      if (isMissingEntitlementError(error)) {
        if (!allowLegacyLoginKeychain) {
          _cachedMissingEntitlementError = error is PlatformException
              ? error
              : null;
          _mode = _MacOsKeychainMode.unavailable;
          _logger.info(
            'macOS Data Protection Keychain unavailable '
            '(errSecMissingEntitlement -34018); '
            'defaulting to encrypted local WalletConnect storage',
          );
          rethrow;
        }
        _logger.info(
          'macOS Data Protection Keychain unavailable '
          '(errSecMissingEntitlement -34018); '
          'using scoped macOS login Keychain',
        );
        return _mode = _MacOsKeychainMode.legacyLogin;
      }
      try {
        await _delegate.delete(
          key: dataProtectionProbeKey,
          mOptions: dataProtectionMacOsOptions,
        );
      } on Object {
        // Best-effort cleanup after non-entitlement probe failure.
      }
      rethrow;
    }
  }

  Future<AppleOptions?> _effectiveMacOsOptions(AppleOptions? explicit) async {
    if (explicit != null || !_isMacOs) {
      return explicit;
    }
    final _MacOsKeychainMode resolved = await _resolveMacOsMode();
    return resolved == _MacOsKeychainMode.legacyLogin
        ? legacyLoginMacOsOptions
        : dataProtectionMacOsOptions;
  }

  bool _isLegacyLoginTarget(AppleOptions? effectiveMOptions) =>
      _isMacOs &&
      effectiveMOptions is MacOsOptions &&
      !effectiveMOptions.usesDataProtectionKeychain;

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      await delete(
        key: key,
        iOptions: iOptions,
        aOptions: aOptions,
        lOptions: lOptions,
        webOptions: webOptions,
        mOptions: mOptions,
        wOptions: wOptions,
      );
      return;
    }
    final AppleOptions? effectiveMOptions = await _effectiveMacOsOptions(
      mOptions,
    );
    if (_isLegacyLoginTarget(effectiveMOptions)) {
      if (_isInternalKey(key)) {
        await _synchronizedLegacyIndex(
          () => _writeRawLegacyWithDuplicateRetry(
            key: key,
            value: value,
            iOptions: iOptions,
            aOptions: aOptions,
            lOptions: lOptions,
            webOptions: webOptions,
            effectiveMOptions: effectiveMOptions,
            wOptions: wOptions,
          ),
        );
        return;
      }
      await _synchronizedLegacyIndex(() async {
        final Set<String> index = await _loadLegacyIndexLocked(
          iOptions: iOptions,
          aOptions: aOptions,
          lOptions: lOptions,
          webOptions: webOptions,
          effectiveMOptions: effectiveMOptions,
          wOptions: wOptions,
        );
        final bool addedToIndex = index.add(key);
        if (addedToIndex) {
          await _persistLegacyIndexLocked(
            keys: index,
            iOptions: iOptions,
            aOptions: aOptions,
            lOptions: lOptions,
            webOptions: webOptions,
            effectiveMOptions: effectiveMOptions,
            wOptions: wOptions,
          );
        }
        try {
          await _writeRawLegacyWithDuplicateRetry(
            key: key,
            value: value,
            iOptions: iOptions,
            aOptions: aOptions,
            lOptions: lOptions,
            webOptions: webOptions,
            effectiveMOptions: effectiveMOptions,
            wOptions: wOptions,
          );
        } on Object {
          if (addedToIndex) {
            try {
              final String? existing = await _readLegacyValueWithBackupRecovery(
                key: key,
                iOptions: iOptions,
                aOptions: aOptions,
                lOptions: lOptions,
                webOptions: webOptions,
                effectiveMOptions: effectiveMOptions,
                wOptions: wOptions,
              );
              if (existing == null) {
                index.remove(key);
                await _persistLegacyIndexLocked(
                  keys: index,
                  iOptions: iOptions,
                  aOptions: aOptions,
                  lOptions: lOptions,
                  webOptions: webOptions,
                  effectiveMOptions: effectiveMOptions,
                  wOptions: wOptions,
                );
              }
            } on Object {
              // Best-effort cleanup of newly indexed key on failed write.
            }
          }
          rethrow;
        }
      });
      return;
    }
    await _writeRawLegacyWithDuplicateRetry(
      key: key,
      value: value,
      iOptions: iOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      effectiveMOptions: effectiveMOptions,
      wOptions: wOptions,
    );
  }

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    final AppleOptions? effectiveMOptions = await _effectiveMacOsOptions(
      mOptions,
    );
    if (_isLegacyLoginTarget(effectiveMOptions)) {
      return await _synchronizedLegacyIndex(
        () => _readLegacyValueWithBackupRecovery(
          key: key,
          iOptions: iOptions,
          aOptions: aOptions,
          lOptions: lOptions,
          webOptions: webOptions,
          effectiveMOptions: effectiveMOptions,
          wOptions: wOptions,
        ),
      );
    }
    return await _delegate.read(
      key: key,
      iOptions: iOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      mOptions: effectiveMOptions,
      wOptions: wOptions,
    );
  }

  @override
  Future<bool> containsKey({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    final AppleOptions? effectiveMOptions = await _effectiveMacOsOptions(
      mOptions,
    );
    if (_isLegacyLoginTarget(effectiveMOptions)) {
      return await _synchronizedLegacyIndex(() async {
        try {
          final bool exists = await _delegate.containsKey(
            key: key,
            iOptions: iOptions,
            aOptions: aOptions,
            lOptions: lOptions,
            webOptions: webOptions,
            mOptions: effectiveMOptions,
            wOptions: wOptions,
          );
          if (exists) {
            return true;
          }
          final String? recovered = await _readLegacyValueWithBackupRecovery(
            key: key,
            iOptions: iOptions,
            aOptions: aOptions,
            lOptions: lOptions,
            webOptions: webOptions,
            effectiveMOptions: effectiveMOptions,
            wOptions: wOptions,
          );
          return recovered != null;
        } on Object catch (error) {
          if (isMissingEntitlementError(error)) {
            final String? existing = await _readLegacyValueWithBackupRecovery(
              key: key,
              iOptions: iOptions,
              aOptions: aOptions,
              lOptions: lOptions,
              webOptions: webOptions,
              effectiveMOptions: effectiveMOptions,
              wOptions: wOptions,
            );
            return existing != null;
          }
          rethrow;
        }
      });
    }
    return await _delegate.containsKey(
      key: key,
      iOptions: iOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      mOptions: effectiveMOptions,
      wOptions: wOptions,
    );
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    final AppleOptions? effectiveMOptions = await _effectiveMacOsOptions(
      mOptions,
    );
    if (_isLegacyLoginTarget(effectiveMOptions)) {
      if (_isInternalKey(key)) {
        await _synchronizedLegacyIndex(
          () => _deleteLegacyEntryWithBackup(
            key: key,
            iOptions: iOptions,
            aOptions: aOptions,
            lOptions: lOptions,
            webOptions: webOptions,
            effectiveMOptions: effectiveMOptions,
            wOptions: wOptions,
          ),
        );
        return;
      }
      await _synchronizedLegacyIndex(() async {
        await _deleteLegacyEntryWithBackup(
          key: key,
          iOptions: iOptions,
          aOptions: aOptions,
          lOptions: lOptions,
          webOptions: webOptions,
          effectiveMOptions: effectiveMOptions,
          wOptions: wOptions,
        );
        try {
          final Set<String> index = await _loadLegacyIndexLocked(
            iOptions: iOptions,
            aOptions: aOptions,
            lOptions: lOptions,
            webOptions: webOptions,
            effectiveMOptions: effectiveMOptions,
            wOptions: wOptions,
          );
          if (index.remove(key)) {
            await _persistLegacyIndexLocked(
              keys: index,
              iOptions: iOptions,
              aOptions: aOptions,
              lOptions: lOptions,
              webOptions: webOptions,
              effectiveMOptions: effectiveMOptions,
              wOptions: wOptions,
            );
          }
        } on Object catch (e) {
          _logger.warning(
            'Deleted macOS legacy Keychain entry $key but failed pruning '
            'key index (${e.runtimeType})',
          );
        }
      });
      return;
    }
    await _deleteLegacyEntryWithBackup(
      key: key,
      iOptions: iOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      effectiveMOptions: effectiveMOptions,
      wOptions: wOptions,
    );
  }

  @override
  Future<Map<String, String>> readAll({
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    final AppleOptions? effectiveMOptions = await _effectiveMacOsOptions(
      mOptions,
    );
    if (_isLegacyLoginTarget(effectiveMOptions)) {
      return await _synchronizedLegacyIndex(
        () => _readAllLegacyLocked(
          iOptions: iOptions,
          aOptions: aOptions,
          lOptions: lOptions,
          webOptions: webOptions,
          effectiveMOptions: effectiveMOptions,
          wOptions: wOptions,
        ),
      );
    }
    final Map<String, String> all = await _delegate.readAll(
      iOptions: iOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      mOptions: effectiveMOptions,
      wOptions: wOptions,
    );
    return _stripInternalKeys(all);
  }

  @override
  Future<void> deleteAll({
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    final AppleOptions? effectiveMOptions = await _effectiveMacOsOptions(
      mOptions,
    );
    if (_isLegacyLoginTarget(effectiveMOptions)) {
      await _synchronizedLegacyIndex(() async {
        final String scopeKey = _legacyIndexScopeKey(effectiveMOptions);
        final Set<String> indexedKeys = await _loadLegacyIndexLocked(
          iOptions: iOptions,
          aOptions: aOptions,
          lOptions: lOptions,
          webOptions: webOptions,
          effectiveMOptions: effectiveMOptions,
          wOptions: wOptions,
        );
        for (final String key in indexedKeys) {
          await _deleteLegacyEntryWithBackup(
            key: key,
            iOptions: iOptions,
            aOptions: aOptions,
            lOptions: lOptions,
            webOptions: webOptions,
            effectiveMOptions: effectiveMOptions,
            wOptions: wOptions,
          );
        }
        await _deleteLegacyEntryWithBackup(
          key: secureStoreProbeKey,
          iOptions: iOptions,
          aOptions: aOptions,
          lOptions: lOptions,
          webOptions: webOptions,
          effectiveMOptions: effectiveMOptions,
          wOptions: wOptions,
        );
        await _deleteLegacyEntryWithBackup(
          key: legacyKeyIndexKey,
          iOptions: iOptions,
          aOptions: aOptions,
          lOptions: lOptions,
          webOptions: webOptions,
          effectiveMOptions: effectiveMOptions,
          wOptions: wOptions,
        );
        _cachedLegacyIndexes[scopeKey] = <String>{};
      });
      return;
    }
    await _delegate.deleteAll(
      iOptions: iOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      mOptions: effectiveMOptions,
      wOptions: wOptions,
    );
  }
}

/// Secure [IStore] implementation that permanently sticks to its fallback store
/// once secure storage fails (including when keychain reads succeed but writes
/// fail, such as unsandboxed macOS environments).
class StickyFallbackSecureStore implements IStore<Map<String, dynamic>> {
  /// Creates a secure store backed by [FlutterSecureStorage] with sticky
  /// fallback to [_fallbackStorage].
  StickyFallbackSecureStore({
    required this._fallbackStorage,
    Map<String, Map<String, dynamic>>? defaultValue,
    FlutterSecureStorage? secureStorage,
    bool? fallbackIsEncrypted,
    Duration? secureStorageIoTimeout,
    Duration? startupReadTimeout,
    Duration? retryPreflightTimeout,
  }) : _map = defaultValue ?? <String, Map<String, dynamic>>{},
       fallbackIsEncrypted =
           fallbackIsEncrypted ??
           _fallbackStorage is EncryptedWalletConnectStore,
       _secureStorage =
           secureStorage ??
           MacOsKeychainFallbackSecureStorage(
             allowLegacyLoginKeychain:
                 !(fallbackIsEncrypted ??
                     _fallbackStorage is EncryptedWalletConnectStore),
           ),
       _secureStorageIoTimeout =
           secureStorageIoTimeout ?? defaultSecureStorageIoTimeout,
       _startupReadTimeout = startupReadTimeout ?? defaultStartupReadTimeout,
       _retryPreflightTimeout =
           retryPreflightTimeout ??
           startupReadTimeout ??
           defaultStartupReadTimeout;

  /// Whether [_fallbackStorage] itself encrypts all persisted entries at rest
  /// (for example via [EncryptedWalletConnectStore]), meaning fallback mode
  /// never writes plaintext transport keys to disk.
  final bool fallbackIsEncrypted;

  /// Upper bound for OS keychain I/O awaited while holding [_mutationQueue]
  /// during init-time transient reconciliation, in-queue retry
  /// writes/verifications/rollback, and post-cutover direct sub-key deletion,
  /// so an unanswered macOS Keychain ACL prompt cannot hang fallback writes or
  /// fallback-mode resets.
  static const Duration defaultSecureStorageIoTimeout = Duration(seconds: 5);

  /// Upper bound for the initial startup `readAll()` in [init].
  ///
  /// Ad-hoc macOS release updates change the binary's CDHash and can trigger
  /// multiple sequential login Keychain password prompts during the first
  /// `readAll()`. Because `Web3WalletService.init()` runs unawaited from
  /// `main()`, allowing a longer bound here lets users finish those prompts
  /// without dropping into plaintext fallback, while still bounding an
  /// abandoned prompt.
  static const Duration defaultStartupReadTimeout = Duration(minutes: 2);

  /// Marker persisted in [_fallbackStorage] once fallback storage becomes
  /// authoritative, including the manifest of unprefixed keys owned by this
  /// store so subsequent launches restore and delete only secure-store entries
  /// without touching unrelated keys sharing [_fallbackStorage].
  static const String fallbackFlagKey = 'secure_store_fallback_mode';

  /// Marker persisted in [_fallbackStorage] tracking owned plaintext fallback
  /// copies that still need to be deleted after OS secure storage has already
  /// become authoritative.
  static const String pendingFallbackCleanupKey =
      'secure_store_pending_fallback_cleanup';

  static const String _fallbackKeysField = 'keys';
  static const String _fallbackAuthoritativeField = 'authoritative';
  static const String _fallbackDeletedKeysField = 'deletedKeys';
  static const String _fallbackReplacedKeysField = 'replacedKeys';
  static const String _fallbackClearedAllField = 'clearedAll';
  static const String _fallbackRetrySubKeysField = 'retrySubKeys';
  static const String _fallbackDeletedSubKeysField = 'deletedSubKeys';

  final Logger _logger = Logger('StickyFallbackSecureStore');
  final FlutterSecureStorage _secureStorage;
  final Duration _secureStorageIoTimeout;
  final Duration _startupReadTimeout;
  final Duration _retryPreflightTimeout;
  final Set<Future<void>> _inFlightOsMutations = <Future<void>>{};
  final Set<String> _uncertainOsKeys = <String>{};
  final Map<String, Map<String, Object?>> _uncertainOsSubKeyDeletions =
      <String, Map<String, Object?>>{};
  final IStore<Map<String, dynamic>> _fallbackStorage;
  final Map<String, Map<String, dynamic>> _map;
  final Set<String> _ownedFallbackKeys = <String>{};
  final Set<String> _osOnlyReadOnlyKeys = <String>{};
  final Map<String, Map<String, String>> _osOnlyReadOnlySubKeys =
      <String, Map<String, String>>{};
  final Map<String, Map<String, dynamic>> _unverifiedOsSurvivorSnapshots =
      <String, Map<String, dynamic>>{};
  final Set<String> _transientDeletedKeys = <String>{};
  final Set<String> _transientReplacedKeys = <String>{};
  final Map<String, Set<String>> _transientRetryWrittenSubKeys =
      <String, Set<String>>{};
  final Map<String, Set<String>> _transientDeletedSubKeys =
      <String, Set<String>>{};
  final Set<String> _pendingFallbackCleanupKeys = <String>{};

  GenericStore<String>? _attachedKeyChain;

  /// Reown's attached live Crypto keychain store, refreshed automatically on
  /// cutover from fallback storage back to OS secure storage.
  GenericStore<String>? get attachedKeyChain => _attachedKeyChain;

  set attachedKeyChain(GenericStore<String>? value) {
    if (identical(_attachedKeyChain, value)) {
      return;
    }
    _attachedKeyChain?.onCreate.unsubscribe(_onAttachedKeyChainCreate);
    _attachedKeyChain?.onUpdate.unsubscribe(_onAttachedKeyChainUpdate);
    _attachedKeyChain = value;
    _attachedKeyChain?.onCreate.subscribe(_onAttachedKeyChainCreate);
    _attachedKeyChain?.onUpdate.subscribe(_onAttachedKeyChainUpdate);
  }

  void _onAttachedKeyChainCreate(StoreCreateEvent<String>? args) {
    final GenericStore<String>? keyChain = _attachedKeyChain;
    if (args == null || keyChain == null) {
      return;
    }
    _clearUncertainSubKeyDeletion(keyChain.storageKey, args.key);
  }

  void _onAttachedKeyChainUpdate(StoreUpdateEvent<String>? args) {
    final GenericStore<String>? keyChain = _attachedKeyChain;
    if (args == null || keyChain == null) {
      return;
    }
    _clearUncertainSubKeyDeletion(keyChain.storageKey, args.key);
  }

  void _clearUncertainSubKeyDeletion(String bucketKey, String subKey) {
    final String prefixedKey = _addPrefix(bucketKey);
    final Map<String, Object?>? pending =
        _uncertainOsSubKeyDeletions[prefixedKey];
    if (pending == null) {
      return;
    }
    pending.remove(subKey);
    if (pending.isEmpty) {
      _uncertainOsSubKeyDeletions.remove(prefixedKey);
    }
  }

  final ValueNotifier<bool> _isUsingFallbackNotifier = ValueNotifier<bool>(
    false,
  );
  Future<void> _mutationQueue = Future<void>.value();
  int _osMutationEpoch = 0;
  int _activeOsMutations = 0;
  Future<
    ({
      Map<String, String>? entries,
      int osMutationEpoch,
      bool osMutationActiveAtStart,
    })
  >?
  _inFlightPreflight;
  bool _initialized = false;
  bool _useFallbackStorage = false;
  bool _fallbackPersisted = false;
  bool _fallbackAuthorityUncertain = false;
  bool _pendingFlagRetirement = false;
  bool _fallbackAuthoritative = false;
  bool _hasFallbackKeyManifest = false;
  bool _isLegacyFallbackMarker = false;
  bool _transientClearedAll = false;
  bool _hasPendingCleanupMarker = false;
  bool _skipAutomaticPostInitRecovery = false;

  void _refreshAttachedKeyChain({
    required GenericStore<String>? trackedKeyChain,
    required Map<String, String>? preRetryKeyChainData,
    required Set<String> mutatedKeyChainSubKeys,
  }) {
    final GenericStore<String>? keyChain = attachedKeyChain;
    if (keyChain == null) {
      return;
    }
    final bool sameTracked = identical(keyChain, trackedKeyChain);
    final Map<String, String> baseline =
        sameTracked && preRetryKeyChainData != null
        ? preRetryKeyChainData
        : const <String, String>{};
    final Set<String> mutated = sameTracked
        ? mutatedKeyChainSubKeys
        : const <String>{};
    final Map<String, dynamic>? latest = _map[_addPrefix(keyChain.storageKey)];
    if (latest == null) {
      keyChain.data.removeWhere(
        (String k, String v) =>
            !mutated.contains(k) && baseline.containsKey(k) && baseline[k] == v,
      );
      return;
    }
    keyChain.data.removeWhere(
      (String k, String v) =>
          !mutated.contains(k) &&
          baseline.containsKey(k) &&
          baseline[k] == v &&
          !latest.containsKey(k),
    );
    for (final MapEntry<String, dynamic> entry in latest.entries) {
      if (mutated.contains(entry.key)) {
        // Mutated live via GenericStore.set()/delete() while retry was in
        // flight; preserve the live state so the queued persist writes it.
        continue;
      }
      final bool existedBeforeRetry = baseline.containsKey(entry.key);
      final bool existsNow = keyChain.data.containsKey(entry.key);
      if (existedBeforeRetry && !existsNow) {
        // Deleted directly from keyChain.data while retry was in flight.
        continue;
      }
      if (!existedBeforeRetry && existsNow) {
        // Added directly to keyChain.data while retry was in flight.
        continue;
      }
      if (existedBeforeRetry &&
          existsNow &&
          keyChain.data[entry.key] != baseline[entry.key]) {
        // Updated directly in keyChain.data while retry was in flight.
        continue;
      }
      try {
        keyChain.data[entry.key] = keyChain.fromJson(entry.value);
      } on Object catch (e) {
        _logger.warning(
          'Failed to hydrate live WalletConnect keychain entry ${entry.key} '
          'after OS recovery (${e.runtimeType})',
        );
      }
    }
  }

  /// Persists a value into [_fallbackStorage], checking the boolean return
  /// value of `SharedPreferences.setString` on non-memory [SharedPrefsStores]
  /// so failed disk writes fail closed instead of silently succeeding.
  Future<void> _setFallbackEntryPersistently(
    String key,
    Map<String, dynamic> value,
  ) async {
    final IStore<Map<String, dynamic>> fallback = _fallbackStorage;
    if (fallback is SharedPrefsStores && !fallback.memoryStore) {
      final String prefixedKey = _addPrefix(key);
      final bool saved = await fallback.prefs.setString(
        prefixedKey,
        jsonEncode(value),
      );
      if (!saved) {
        throw StateError('SharedPreferences.setString returned false for $key');
      }
      fallback.map[prefixedKey] = value;
      return;
    }
    await fallback.set(key, value);
  }

  /// Removes a key from [_fallbackStorage] persistently, checking the boolean
  /// return value of `SharedPreferences.remove` on non-memory
  /// [SharedPrefsStores] so a failed disk write on Linux/Windows never clears
  /// pending cleanup state while the plaintext copy remains on disk.
  Future<void> _deleteFallbackEntryPersistently(String key) async {
    final IStore<Map<String, dynamic>> fallback = _fallbackStorage;
    if (fallback is SharedPrefsStores && !fallback.memoryStore) {
      final String prefixedKey = _addPrefix(key);
      final bool removed = await fallback.prefs.remove(prefixedKey);
      if (!removed) {
        try {
          await fallback.prefs.reload();
        } on Object {
          // Best-effort cache refresh after failed disk write.
        }
        throw StateError('SharedPreferences.remove returned false for $key');
      }
      fallback.map.remove(prefixedKey);
      return;
    }
    await fallback.delete(key);
  }

  static bool _subKeyMapsEqual(
    Map<String, Set<String>> a,
    Map<String, Set<String>> b,
  ) {
    if (a.length != b.length) {
      return false;
    }
    for (final MapEntry<String, Set<String>> entry in a.entries) {
      final Set<String>? other = b[entry.key];
      if (other == null ||
          other.length != entry.value.length ||
          !other.containsAll(entry.value)) {
        return false;
      }
    }
    return true;
  }

  static Map<String, Set<String>> _cloneSubKeyMap(
    Map<String, Set<String>> source,
  ) {
    return <String, Set<String>>{
      for (final MapEntry<String, Set<String>> entry in source.entries)
        if (entry.value.isNotEmpty) entry.key: Set<String>.from(entry.value),
    };
  }

  static Map<String, dynamic> _filterDeletedSubKeys(
    Map<String, dynamic> source,
    Set<String>? deletedSubKeys,
  ) {
    if (deletedSubKeys == null || deletedSubKeys.isEmpty) {
      return Map<String, dynamic>.from(source);
    }
    return <String, dynamic>{
      for (final MapEntry<String, dynamic> entry in source.entries)
        if (!deletedSubKeys.contains(entry.key)) entry.key: entry.value,
    };
  }

  bool get _hasPendingFallbackCleanup =>
      _pendingFallbackCleanupKeys.isNotEmpty || _hasPendingCleanupMarker;

  /// Whether [init] has completed for this store instance.
  bool get isInitialized => _initialized;

  /// Configured timeout bound for OS keychain I/O awaited during recovery and
  /// guarded operations.
  Duration get secureStorageIoTimeout => _secureStorageIoTimeout;

  /// Configured timeout bound for the initial startup `readAll()` in [init].
  Duration get startupReadTimeout => _startupReadTimeout;

  /// Configured timeout bound for user-initiated [retrySecureStorage]
  /// preflight probes (outside [_mutationQueue]), giving users enough time to
  /// answer interactive macOS login Keychain password prompts without timing
  /// out prematurely.
  Duration get retryPreflightTimeout => _retryPreflightTimeout;

  /// Underlying [FlutterSecureStorage] instance used for OS keychain I/O.
  @visibleForTesting
  FlutterSecureStorage get secureStorage => _secureStorage;

  /// Whether this store is using [_fallbackStorage] or still has undeleted
  /// plaintext fallback copies pending cleanup.
  bool get isUsingFallback => _useFallbackStorage || _hasPendingFallbackCleanup;

  /// Whether this store is currently falling back to an **unencrypted**
  /// [_fallbackStorage] (such as raw `SharedPreferences`). Returns `false` when
  /// [_fallbackStorage] is encrypted at rest ([fallbackIsEncrypted]).
  bool get isUsingUnencryptedFallback =>
      isUsingFallback && !fallbackIsEncrypted;

  /// Whether automatic background post-init OS keychain recovery should be
  /// skipped for this session because [init] already determined that either:
  /// - the user explicitly canceled (`-128`) or timed out an OS keychain prompt
  ///   during [init] (preventing a duplicate back-to-back prompt), or
  /// - macOS Data Protection Keychain is unentitled (`-34018`) and keys are
  ///   already encrypted at rest in [_fallbackStorage].
  bool get shouldSkipImmediateStartupRecovery => _skipAutomaticPostInitRecovery;

  /// Whether this store is currently operating in non-authoritative transient
  /// fallback mode (meaning OS keychain entries may still exist unseen and
  /// will be merged on reconciliation).
  bool get isUsingNonAuthoritativeFallback =>
      _useFallbackStorage && !_fallbackAuthoritative;

  /// Reactive notification whenever [isUsingFallback] changes (either because
  /// OS secure storage failed or because [retrySecureStorage] succeeded).
  ValueListenable<bool> get isUsingFallbackListenable =>
      _isUsingFallbackNotifier;

  void _syncFallbackNotifier() {
    final bool effective = isUsingFallback;
    if (_isUsingFallbackNotifier.value != effective) {
      _isUsingFallbackNotifier.value = effective;
    }
  }

  /// Synchronizes pre-upgrade fallback buckets durably imported into
  /// [_fallbackStorage] (such as macOS legacy `login.keychain-db` transport
  /// keys) into this store's in-memory cache and Reown's live
  /// [attachedKeyChain] (`GenericStore.data`) so active sessions can decrypt
  /// immediately and subsequent `keyChain.set()` writes do not overwrite
  /// imported keys with a stale pre-import snapshot.
  ///
  /// Returns `true` when synchronization succeeded (or was unnecessary because
  /// [init] has not run yet and will read directly from [_fallbackStorage]),
  /// and `false` if live synchronization could not be completed.
  Future<bool> syncImportedFallbackBuckets(
    Map<String, Map<String, dynamic>> mergedBuckets, {
    String? overrideClientSeed,
    GenericStore<String>? extraKeyChain,
    Set<String> excludedKeyChainSubKeys = const <String>{},
  }) => _synchronized(() async {
    if (mergedBuckets.isEmpty) {
      return true;
    }
    if (!_initialized) {
      // init() has not run yet and will load the persisted buckets directly
      // from _fallbackStorage when it runs.
      return true;
    }
    if (!_useFallbackStorage) {
      // OS secure storage is authoritative for this session; fallback import
      // alone has not populated the live OS store.
      return false;
    }
    const String keyChainBucketKey =
        '${StoreVersions.VERSION_KEYCHAIN}//'
        '${StoreVersions.CONTEXT_KEYCHAIN}';
    final List<GenericStore<String>> liveKeyChains = <GenericStore<String>>[
      ?attachedKeyChain,
      if (extraKeyChain != null && !identical(extraKeyChain, attachedKeyChain))
        extraKeyChain,
    ];
    final Map<GenericStore<String>, Map<String, String>> preAwaitLiveData =
        <GenericStore<String>, Map<String, String>>{
          for (final GenericStore<String> keyChain in liveKeyChains)
            keyChain: Map<String, String>.from(keyChain.data),
        };

    bool fallbackNeedsPersist = false;
    final Map<String, Map<String, dynamic>> updatedBuckets =
        <String, Map<String, dynamic>>{};

    for (final MapEntry<String, Map<String, dynamic>> entry
        in mergedBuckets.entries) {
      final String unprefixed = entry.key.startsWith(storagePrefix)
          ? entry.key.substring(storagePrefix.length)
          : entry.key;
      final String prefixed = _addPrefix(unprefixed);
      final Map<String, dynamic> incoming = Map<String, dynamic>.from(
        entry.value,
      );
      final Map<String, dynamic> filteredIncoming;
      if ((_transientClearedAll ||
              _transientDeletedKeys.contains(unprefixed)) &&
          unprefixed != StoreVersions.CONTEXT_KEYCHAIN) {
        filteredIncoming = <String, dynamic>{};
      } else {
        filteredIncoming = Map<String, dynamic>.from(incoming);
        final Set<String>? deletedSubKeys =
            _transientDeletedSubKeys[unprefixed];
        if (deletedSubKeys != null && deletedSubKeys.isNotEmpty) {
          filteredIncoming.removeWhere(
            (String k, _) => deletedSubKeys.contains(k),
          );
        }
        if (unprefixed == keyChainBucketKey &&
            excludedKeyChainSubKeys.isNotEmpty) {
          filteredIncoming.removeWhere(
            (String k, _) => excludedKeyChainSubKeys.contains(k),
          );
        }
      }
      final Map<String, dynamic>? current = _map[prefixed];
      final Map<String, dynamic> merged = <String, dynamic>{
        ...filteredIncoming,
        ...?current,
      };
      for (final GenericStore<String> keyChain in liveKeyChains) {
        if (keyChain.storageKey == unprefixed) {
          merged.addAll(preAwaitLiveData[keyChain]!);
        }
      }
      if (unprefixed == keyChainBucketKey &&
          overrideClientSeed != null &&
          !_transientClearedAll &&
          !_transientDeletedKeys.contains(unprefixed) &&
          !(_transientDeletedSubKeys[unprefixed]?.contains('CLIENT_SEED') ??
              false) &&
          !excludedKeyChainSubKeys.contains('CLIENT_SEED')) {
        merged['CLIENT_SEED'] = overrideClientSeed;
      }
      if (merged.length != incoming.length ||
          merged.entries.any(
            (MapEntry<String, dynamic> e) => incoming[e.key] != e.value,
          )) {
        fallbackNeedsPersist = true;
      }
      updatedBuckets[unprefixed] = merged;
    }

    final Map<GenericStore<String>, Map<String, String>> hydratedByStore =
        <GenericStore<String>, Map<String, String>>{};
    for (final GenericStore<String> keyChain in liveKeyChains) {
      final Map<String, dynamic>? mergedBucket =
          updatedBuckets[keyChain.storageKey];
      if (mergedBucket == null) {
        continue;
      }
      final Map<String, String> hydrated = <String, String>{};
      try {
        for (final MapEntry<String, dynamic> entry in mergedBucket.entries) {
          hydrated[entry.key] = keyChain.fromJson(entry.value);
        }
      } on Object catch (error) {
        _logger.warning(
          'Failed hydrating imported legacy keychain bucket '
          '${keyChain.storageKey} into live GenericStore '
          '(${error.runtimeType})',
        );
        return false;
      }
      hydratedByStore[keyChain] = hydrated;
    }

    final Map<GenericStore<String>, Set<String>> mutatedDuringAwait =
        <GenericStore<String>, Set<String>>{
          for (final GenericStore<String> keyChain in liveKeyChains)
            keyChain: <String>{},
        };
    final List<void Function()> unsubscribers = <void Function()>[];
    if (fallbackNeedsPersist) {
      for (final GenericStore<String> keyChain in liveKeyChains) {
        void onCreate(StoreCreateEvent<String>? args) {
          if (args != null) {
            mutatedDuringAwait[keyChain]!.add(args.key);
          }
        }

        void onUpdate(StoreUpdateEvent<String>? args) {
          if (args != null) {
            mutatedDuringAwait[keyChain]!.add(args.key);
          }
        }

        void onDelete(StoreDeleteEvent<String>? args) {
          if (args != null) {
            mutatedDuringAwait[keyChain]!.add(args.key);
          }
        }

        keyChain.onCreate.subscribe(onCreate);
        keyChain.onUpdate.subscribe(onUpdate);
        keyChain.onDelete.subscribe(onDelete);
        unsubscribers.add(() {
          keyChain.onCreate.unsubscribe(onCreate);
          keyChain.onUpdate.unsubscribe(onUpdate);
          keyChain.onDelete.unsubscribe(onDelete);
        });
      }
      try {
        for (final MapEntry<String, Map<String, dynamic>> entry
            in updatedBuckets.entries) {
          await _setFallbackEntryPersistently(entry.key, entry.value);
        }
      } on Object catch (error) {
        _logger.warning(
          'Failed persisting merged live keychain entries after legacy import '
          '(${error.runtimeType})',
        );
        return false;
      } finally {
        for (final void Function() unsubscribe in unsubscribers) {
          unsubscribe();
        }
      }
    }

    for (final MapEntry<String, Map<String, dynamic>> entry
        in updatedBuckets.entries) {
      _map[_addPrefix(entry.key)] = Map<String, dynamic>.from(entry.value);
      _ownedFallbackKeys.add(entry.key);
    }
    for (final MapEntry<GenericStore<String>, Map<String, String>> entry
        in hydratedByStore.entries) {
      final GenericStore<String> keyChain = entry.key;
      final Map<String, String> baseline = preAwaitLiveData[keyChain]!;
      final Set<String> mutated = mutatedDuringAwait[keyChain]!;
      final Map<String, dynamic>? liveMapBucket =
          _map[_addPrefix(keyChain.storageKey)];
      for (final MapEntry<String, String> kv in entry.value.entries) {
        final bool changedLive =
            mutated.contains(kv.key) ||
            keyChain.data.containsKey(kv.key) != baseline.containsKey(kv.key) ||
            keyChain.data[kv.key] != baseline[kv.key];
        if (changedLive) {
          // Preserve live GenericStore mutations made while persistence was
          // awaiting so queued SDK persists write the newer live state.
          if (liveMapBucket != null) {
            if (keyChain.data.containsKey(kv.key)) {
              liveMapBucket[kv.key] = keyChain.data[kv.key];
            } else {
              liveMapBucket.remove(kv.key);
            }
          }
          continue;
        }
        keyChain.data[kv.key] = kv.value;
      }
    }
    return true;
  });

  /// Records deleted sub-keys inside a map bucket (such as Reown's
  /// `0.3//keychain` bucket) while operating in non-authoritative transient
  /// fallback mode, so subsequent OS keychain reconciliation deletes those
  /// sub-keys even when they existed only in the unavailable OS keychain.
  ///
  /// If OS secure storage became authoritative concurrently before this call
  /// acquired the mutation queue, any matching sub-keys present in the live
  /// bucket are removed directly from OS storage and [attachedKeyChain].
  Future<void> recordTransientSubKeyDeletions(
    String bucketKey,
    Iterable<String> subKeys,
  ) async {
    _checkInitialized();
    final GenericStore<String>? trackedKeyChain = attachedKeyChain;
    final bool trackKeyChain =
        trackedKeyChain != null && trackedKeyChain.storageKey == bucketKey;
    final Set<String> mutatedDuringDelete = <String>{};
    void onCreate(StoreCreateEvent<String>? args) {
      if (args != null) {
        mutatedDuringDelete.add(args.key);
      }
    }

    void onUpdate(StoreUpdateEvent<String>? args) {
      if (args != null) {
        mutatedDuringDelete.add(args.key);
      }
    }

    if (trackKeyChain) {
      trackedKeyChain.onCreate.subscribe(onCreate);
      trackedKeyChain.onUpdate.subscribe(onUpdate);
    }
    final Map<String, String>? preDeleteKeyChainData = trackKeyChain
        ? Map<String, String>.from(trackedKeyChain.data)
        : null;
    try {
      await _synchronized(
        () => _recordTransientSubKeyDeletionsLocked(
          bucketKey,
          subKeys,
          trackedKeyChain: trackKeyChain ? trackedKeyChain : null,
          preDeleteKeyChainData: preDeleteKeyChainData,
          mutatedKeyChainSubKeys: mutatedDuringDelete,
        ),
      );
    } finally {
      if (trackKeyChain) {
        trackedKeyChain.onCreate.unsubscribe(onCreate);
        trackedKeyChain.onUpdate.unsubscribe(onUpdate);
      }
    }
  }

  void _pruneAttachedKeyChainAfterDelete({
    required String bucketKey,
    required Set<String> normalizedSubKeys,
    required GenericStore<String>? trackedKeyChain,
    required Map<String, String>? preDeleteKeyChainData,
    required Set<String> mutatedKeyChainSubKeys,
    Map<String, Object?> removedOsValues = const <String, Object?>{},
  }) {
    final GenericStore<String>? keyChain = attachedKeyChain;
    if (keyChain == null || keyChain.storageKey != bucketKey) {
      return;
    }
    final bool sameTracked = identical(keyChain, trackedKeyChain);
    final Map<String, String> baseline =
        sameTracked && preDeleteKeyChainData != null
        ? preDeleteKeyChainData
        : const <String, String>{};
    final Set<String> mutated = sameTracked
        ? mutatedKeyChainSubKeys
        : const <String>{};
    for (final String subKey in normalizedSubKeys) {
      if (mutated.contains(subKey) || !keyChain.data.containsKey(subKey)) {
        continue;
      }
      final String? liveValue = keyChain.data[subKey];
      final bool matchesBaseline =
          baseline.containsKey(subKey) && baseline[subKey] == liveValue;
      final bool matchesRemovedOsValue =
          removedOsValues.containsKey(subKey) &&
          removedOsValues[subKey] == liveValue;
      if (matchesBaseline || matchesRemovedOsValue) {
        keyChain.data.remove(subKey);
      }
    }
  }

  Future<T> _runBoundedOsMutation<T>(Future<T> Function() operation) {
    _activeOsMutations++;
    _osMutationEpoch++;
    final Future<T> tracked = Future<T>.sync(operation);
    late final Future<void> settlement;
    settlement = tracked
        .then<void>((_) {}, onError: (Object _) {})
        .whenComplete(() {
          _inFlightOsMutations.remove(settlement);
          _osMutationEpoch++;
          _activeOsMutations--;
        });
    _inFlightOsMutations.add(settlement);
    return tracked.timeout(_secureStorageIoTimeout);
  }

  /// Waits for any previously timed-out OS keychain mutations to settle before
  /// taking a fresh OS snapshot or issuing a newer conflicting OS mutation or
  /// cutover. Returns `false` if unsettled mutations remain after [timeout].
  Future<bool> _awaitInFlightOsMutations({Duration? timeout}) async {
    final Stopwatch? stopwatch = timeout != null
        ? (Stopwatch()..start())
        : null;
    while (_inFlightOsMutations.isNotEmpty) {
      final List<Future<void>> pending = List<Future<void>>.from(
        _inFlightOsMutations,
      );
      try {
        final Future<void> waitAll = Future.wait<void>(pending);
        if (timeout != null) {
          final Duration remaining = timeout - stopwatch!.elapsed;
          if (remaining <= Duration.zero) {
            return false;
          }
          await waitAll.timeout(remaining);
        } else {
          await waitAll;
        }
      } on TimeoutException {
        return false;
      }
    }
    return true;
  }

  Future<Map<String, dynamic>?> _readSettledOsBucketLocked(
    String prefixedKey,
  ) async {
    final String? rawOsValue = await _secureStorage
        .read(key: prefixedKey)
        .timeout(_secureStorageIoTimeout);
    if (rawOsValue == null) {
      return null;
    }
    final dynamic decoded = jsonDecode(rawOsValue);
    if (decoded is! Map<String, dynamic>) {
      throw StateError(
        'OS secure storage entry for $prefixedKey is not a JSON map',
      );
    }
    return Map<String, dynamic>.from(decoded);
  }

  Future<void> _recordTransientSubKeyDeletionsLocked(
    String bucketKey,
    Iterable<String> subKeys, {
    required GenericStore<String>? trackedKeyChain,
    required Map<String, String>? preDeleteKeyChainData,
    required Set<String> mutatedKeyChainSubKeys,
  }) async {
    if (bucketKey.isEmpty ||
        bucketKey == fallbackFlagKey ||
        bucketKey == pendingFallbackCleanupKey) {
      return;
    }
    final Set<String> normalizedSubKeys = subKeys
        .where((String k) => k.isNotEmpty)
        .toSet();
    if (normalizedSubKeys.isEmpty) {
      return;
    }

    if (!_useFallbackStorage) {
      // OS secure storage became authoritative concurrently (e.g., via an
      // in-flight retrySecureStorage cutover). Wait for any timed-out OS
      // mutations to settle and reconcile against the verified OS bucket before
      // computing the replacement so a prior settled deletion is never
      // resurrected by a stale in-memory _map snapshot or attachedKeyChain.
      final String prefixedKey = _addPrefix(bucketKey);
      bool waitedForSettlement = false;
      if (_inFlightOsMutations.isNotEmpty) {
        waitedForSettlement = true;
        if (!await _awaitInFlightOsMutations(
          timeout: _secureStorageIoTimeout,
        )) {
          throw TimeoutException(
            'Timed out waiting for prior OS keychain mutation to settle',
            _secureStorageIoTimeout,
          );
        }
      }
      if (waitedForSettlement ||
          _uncertainOsKeys.contains(prefixedKey) ||
          _uncertainOsSubKeyDeletions.containsKey(prefixedKey)) {
        final Map<String, dynamic>? settledBucket =
            await _readSettledOsBucketLocked(prefixedKey);
        if (settledBucket == null) {
          _map.remove(prefixedKey);
        } else {
          _map[prefixedKey] = settledBucket;
        }
        _uncertainOsKeys.remove(prefixedKey);
        final Map<String, Object?>? priorUncertainSubKeys =
            _uncertainOsSubKeyDeletions.remove(prefixedKey);
        if (priorUncertainSubKeys != null && priorUncertainSubKeys.isNotEmpty) {
          final Map<String, Object?> confirmedAbsentPrior = <String, Object?>{};
          for (final MapEntry<String, Object?> entry
              in priorUncertainSubKeys.entries) {
            if (settledBucket == null ||
                !settledBucket.containsKey(entry.key)) {
              confirmedAbsentPrior[entry.key] = entry.value;
            }
          }
          if (confirmedAbsentPrior.isNotEmpty) {
            _pruneAttachedKeyChainAfterDelete(
              bucketKey: bucketKey,
              normalizedSubKeys: confirmedAbsentPrior.keys.toSet(),
              trackedKeyChain: trackedKeyChain,
              preDeleteKeyChainData: null,
              mutatedKeyChainSubKeys: mutatedKeyChainSubKeys,
              removedOsValues: confirmedAbsentPrior,
            );
          }
        }
      }

      final Map<String, dynamic>? currentBucket = _map[prefixedKey];
      final Map<String, Object?> removedOsValues = <String, Object?>{};
      final bool sameTracked =
          trackedKeyChain != null &&
          identical(attachedKeyChain, trackedKeyChain);
      if (currentBucket != null) {
        final Map<String, dynamic> updated = Map<String, dynamic>.from(
          currentBucket,
        );
        bool removedAny = false;
        for (final String subKey in normalizedSubKeys) {
          if (sameTracked && mutatedKeyChainSubKeys.contains(subKey)) {
            continue;
          }
          if (updated.containsKey(subKey)) {
            removedOsValues[subKey] = updated.remove(subKey);
            removedAny = true;
          }
        }
        if (removedAny) {
          final String encoded = jsonEncode(updated);
          try {
            await _runBoundedOsMutation<void>(
              () => _secureStorage.write(key: prefixedKey, value: encoded),
            );
            final String? verified = await _secureStorage
                .read(key: prefixedKey)
                .timeout(_secureStorageIoTimeout);
            if (verified != encoded) {
              throw StateError(
                'OS secure storage write verification failed for $prefixedKey',
              );
            }
            _uncertainOsKeys.remove(prefixedKey);
            _map[prefixedKey] = updated;
          } on Object {
            _uncertainOsKeys.add(prefixedKey);
            final Map<String, Object?> pendingUncertain =
                _uncertainOsSubKeyDeletions.putIfAbsent(
                  prefixedKey,
                  () => <String, Object?>{},
                );
            for (final MapEntry<String, Object?> entry
                in removedOsValues.entries) {
              if (!(sameTracked &&
                  mutatedKeyChainSubKeys.contains(entry.key))) {
                pendingUncertain[entry.key] = entry.value;
              }
            }
            if (pendingUncertain.isEmpty) {
              _uncertainOsSubKeyDeletions.remove(prefixedKey);
            }
            rethrow;
          }
        }
      }
      _pruneAttachedKeyChainAfterDelete(
        bucketKey: bucketKey,
        normalizedSubKeys: normalizedSubKeys,
        trackedKeyChain: trackedKeyChain,
        preDeleteKeyChainData: preDeleteKeyChainData,
        mutatedKeyChainSubKeys: mutatedKeyChainSubKeys,
        removedOsValues: removedOsValues,
      );
      return;
    }

    if (_fallbackAuthoritative) {
      // Authoritative fallback is already the source of truth (e.g., if OS
      // storage fell back after cutover). Still prune any remaining target
      // sub-keys from the authoritative fallback bucket so a pending
      // post-cutover deletion never silently no-ops. On a cache miss (such as
      // a legacy authoritative marker without a keys manifest), lazily read
      // the bucket using ownership-aware lookup and propagate read failures.
      final String prefixedKey = _addPrefix(bucketKey);
      Map<String, dynamic>? currentBucket = _map[prefixedKey];
      if (currentBucket == null &&
          _canLazyReadFromFallback(bucketKey) &&
          _fallbackStorage.has(bucketKey)) {
        final Map<String, dynamic>? loaded = _fallbackStorage.get(bucketKey);
        if (loaded == null) {
          throw StateError(
            'Authoritative fallback entry $bucketKey exists but returned null',
          );
        }
        currentBucket = Map<String, dynamic>.from(loaded);
        _map[prefixedKey] = currentBucket;
        if (!_isLegacyFallbackMarker) {
          _ownedFallbackKeys.add(bucketKey);
        }
      }
      final Map<String, Object?> removedFallbackValues = <String, Object?>{};
      final bool sameTracked =
          trackedKeyChain != null &&
          identical(attachedKeyChain, trackedKeyChain);
      if (currentBucket != null) {
        final Map<String, dynamic> updated = Map<String, dynamic>.from(
          currentBucket,
        );
        bool removedAny = false;
        for (final String subKey in normalizedSubKeys) {
          if (sameTracked && mutatedKeyChainSubKeys.contains(subKey)) {
            continue;
          }
          if (updated.containsKey(subKey)) {
            removedFallbackValues[subKey] = updated.remove(subKey);
            removedAny = true;
          }
        }
        if (removedAny) {
          await _ensureFallbackAuthorityBeforeMutation();
          await _setFallbackEntryPersistently(bucketKey, updated);
          if (!_isLegacyFallbackMarker && _ownedFallbackKeys.add(bucketKey)) {
            await _persistFallbackFlag(_ownedFallbackKeys, authoritative: true);
            _fallbackPersisted = true;
          }
          _map[prefixedKey] = updated;
        }
      }
      _pruneAttachedKeyChainAfterDelete(
        bucketKey: bucketKey,
        normalizedSubKeys: normalizedSubKeys,
        trackedKeyChain: trackedKeyChain,
        preDeleteKeyChainData: preDeleteKeyChainData,
        mutatedKeyChainSubKeys: mutatedKeyChainSubKeys,
        removedOsValues: removedFallbackValues,
      );
      return;
    }
    if (_isLegacyFallbackMarker) {
      return;
    }

    await _ensureFallbackAuthorityBeforeMutation();

    final Map<String, Set<String>> nextDeletedSubKeys = _cloneSubKeyMap(
      _transientDeletedSubKeys,
    );
    final Set<String> bucketDeleted = nextDeletedSubKeys.putIfAbsent(
      bucketKey,
      () => <String>{},
    );
    final int beforeLen = bucketDeleted.length;
    bucketDeleted.addAll(normalizedSubKeys);

    final Map<String, Set<String>> nextRetrySubKeys = _cloneSubKeyMap(
      _transientRetryWrittenSubKeys,
    );
    bool retryChanged = false;
    final Set<String>? bucketRetry = nextRetrySubKeys[bucketKey];
    if (bucketRetry != null) {
      for (final String subKey in normalizedSubKeys) {
        if (bucketRetry.remove(subKey)) {
          retryChanged = true;
        }
      }
      if (bucketRetry.isEmpty) {
        nextRetrySubKeys.remove(bucketKey);
      }
    }

    final bool needsFlagWrite =
        !_fallbackPersisted ||
        !_hasFallbackKeyManifest ||
        bucketDeleted.length != beforeLen ||
        retryChanged;
    if (needsFlagWrite) {
      await _persistFallbackFlag(
        _ownedFallbackKeys,
        authoritative: false,
        deletedKeys: _transientDeletedKeys,
        replacedKeys: _transientReplacedKeys,
        retryWrittenSubKeys: nextRetrySubKeys,
        deletedSubKeys: nextDeletedSubKeys,
        clearedAll: _transientClearedAll,
      );
      _fallbackPersisted = true;
      _hasFallbackKeyManifest = true;
    }

    _transientDeletedSubKeys
      ..clear()
      ..addAll(nextDeletedSubKeys);
    _transientRetryWrittenSubKeys
      ..clear()
      ..addAll(nextRetrySubKeys);

    final String prefixedKey = _addPrefix(bucketKey);
    try {
      if (_ownedFallbackKeys.contains(bucketKey) &&
          !_osOnlyReadOnlyKeys.contains(bucketKey) &&
          _fallbackStorage.has(bucketKey)) {
        Map<String, dynamic>? currentFallbackBucket;
        try {
          currentFallbackBucket = _fallbackStorage.get(bucketKey);
        } on Object {
          currentFallbackBucket = null;
        }
        if (currentFallbackBucket != null) {
          final Map<String, dynamic> pruned = Map<String, dynamic>.from(
            currentFallbackBucket,
          );
          bool removedAny = false;
          for (final String subKey in normalizedSubKeys) {
            if (pruned.remove(subKey) != null) {
              removedAny = true;
            }
          }
          if (removedAny) {
            await _setFallbackEntryPersistently(bucketKey, pruned);
          }
        }
      }
    } finally {
      // Once the tombstone is durably persisted in fallbackFlagKey, always
      // invalidate stale in-memory and attached-keychain entries even if
      // pruning the plaintext fallback bucket fails, so a subsequent unrelated
      // GenericStore.persist() cannot re-submit the deleted sub-key and clear
      // its tombstone while keeping plaintext cleanup retryable.
      final Map<String, String>? osOnlyBucket =
          _osOnlyReadOnlySubKeys[bucketKey];
      if (osOnlyBucket != null) {
        normalizedSubKeys.forEach(osOnlyBucket.remove);
        if (osOnlyBucket.isEmpty) {
          _osOnlyReadOnlySubKeys.remove(bucketKey);
        }
      }
      final Map<String, dynamic>? unverifiedBucket =
          _unverifiedOsSurvivorSnapshots[bucketKey];
      if (unverifiedBucket != null) {
        normalizedSubKeys.forEach(unverifiedBucket.remove);
        // Keep the empty map entry so Retry still knows this bucket had a
        // failed startup overwrite and can repair a truncated/corrupt OS copy
        // into an empty map if all remaining survivors were later deleted.
      }
      final Map<String, dynamic>? inMemoryBucket = _map[prefixedKey];
      if (inMemoryBucket != null) {
        normalizedSubKeys.forEach(inMemoryBucket.remove);
      }

      _pruneAttachedKeyChainAfterDelete(
        bucketKey: bucketKey,
        normalizedSubKeys: normalizedSubKeys,
        trackedKeyChain: trackedKeyChain,
        preDeleteKeyChainData: preDeleteKeyChainData,
        mutatedKeyChainSubKeys: mutatedKeyChainSubKeys,
      );
    }
  }

  Future<
    ({
      Map<String, String>? entries,
      int osMutationEpoch,
      bool osMutationActiveAtStart,
    })
  >
  _runCoalescedPreflight() {
    final Future<
      ({
        Map<String, String>? entries,
        int osMutationEpoch,
        bool osMutationActiveAtStart,
      })
    >?
    existing = _inFlightPreflight;
    if (existing != null) {
      return existing;
    }
    final int capturedEpoch = _osMutationEpoch;
    final bool mutationActiveAtStart = _activeOsMutations > 0;
    late final Future<
      ({
        Map<String, String>? entries,
        int osMutationEpoch,
        bool osMutationActiveAtStart,
      })
    >
    flight;
    flight = _preflightProbeAndSnapshotOsStorage()
        .then(
          (Map<String, String>? entries) => (
            entries: entries,
            osMutationEpoch: capturedEpoch,
            osMutationActiveAtStart: mutationActiveAtStart,
          ),
        )
        .whenComplete(() {
          if (identical(_inFlightPreflight, flight)) {
            _inFlightPreflight = null;
          }
        });
    _inFlightPreflight = flight;
    return flight;
  }

  Future<Map<String, String>?> _preflightProbeAndSnapshotOsStorage() async {
    final String probeKey = '${storagePrefix}secure_store_probe';
    const String probeValue = 'ok';
    try {
      await _secureStorage.write(key: probeKey, value: probeValue);
      final String? readBack = await _secureStorage.read(key: probeKey);
      await _secureStorage.delete(key: probeKey);
      if (readBack != probeValue) {
        return null;
      }
      return await _secureStorage.readAll();
    } on Object catch (e) {
      try {
        await _secureStorage.delete(key: probeKey);
      } on Object {
        // Best-effort cleanup of probe key.
      }
      _logger.warning(
        'Background OS keychain probe failed (${e.runtimeType}); '
        'remaining on fallback store',
      );
      return null;
    }
  }

  /// Probes OS secure storage and, if working, reconciles and migrates all
  /// owned entries back from plaintext fallback storage into the OS keychain,
  /// retiring [fallbackFlagKey] only after every write and deletion is
  /// verified in OS secure storage and returning `true` only after all
  /// plaintext fallback copies are also removed.
  ///
  /// When [preflightOutsideQueue] is `true`, the initial OS keychain probe and
  /// `readAll()` snapshot execute outside [_mutationQueue] (coalescing with
  /// any in-flight preflight) so an unanswered OS keychain ACL prompt never
  /// blocks live fallback reads, writes, or wallet resets. [shouldAbort] is
  /// checked before entering the mutation queue, between OS operations, and
  /// before retiring [fallbackFlagKey] so concurrent wallet resets abort stale
  /// background recovery cleanly.
  ///
  /// [init] remains strictly sticky-forever on authoritative markers to
  /// preserve crash-safety invariants; this method is invoked on explicit user
  /// retry or one-shot post-init background recovery by `Web3WalletService`.
  Future<bool> retrySecureStorage({
    bool preflightOutsideQueue = false,
    Duration? preflightTimeout,
    bool Function()? shouldAbort,
  }) async {
    if (shouldAbort?.call() ?? false) {
      return false;
    }

    Map<String, String>? prefetchedRawOsEntries;
    int? preflightOsMutationEpoch;
    bool preflightOsMutationActiveAtStart = false;

    if (preflightOutsideQueue) {
      if (!_initialized) {
        return false;
      }
      if (!_useFallbackStorage) {
        if (!_hasPendingFallbackCleanup) {
          return true;
        }
      } else {
        if (_isLegacyFallbackMarker || !_hasFallbackKeyManifest) {
          _logger.warning(
            'Cannot safely migrate legacy fallback store without key manifest; '
            'remaining on fallback store',
          );
          return false;
        }
        final Stopwatch? preflightStopwatch = preflightTimeout != null
            ? (Stopwatch()..start())
            : null;
        if (_inFlightOsMutations.isNotEmpty) {
          // When preflightTimeout is null (background startup recovery), wait
          // outside _mutationQueue until the unsettled OS mutation finishes so
          // a late Keychain ACL approval automatically completes recovery
          // without blocking init, fallback writes, or resets. User-initiated
          // retries pass an explicit preflightTimeout and remain bounded.
          if (!await _awaitInFlightOsMutations(timeout: preflightTimeout)) {
            _logger.warning(
              'Prior timed-out OS keychain mutation is still unsettled; '
              'deferring OS keychain preflight',
            );
            return false;
          }
          if (shouldAbort?.call() ?? false) {
            return false;
          }
        }
        final Duration? remainingPreflightTimeout;
        if (preflightTimeout != null) {
          final Duration remaining =
              preflightTimeout - preflightStopwatch!.elapsed;
          if (remaining <= Duration.zero) {
            _logger.warning(
              'OS keychain retry preflight budget exhausted waiting for prior '
              'OS mutation settlement; remaining on fallback store',
            );
            return false;
          }
          remainingPreflightTimeout = remaining;
        } else {
          remainingPreflightTimeout = null;
        }
        final Future<
          ({
            Map<String, String>? entries,
            int osMutationEpoch,
            bool osMutationActiveAtStart,
          })
        >
        preflightFuture = _runCoalescedPreflight();
        final ({
          Map<String, String>? entries,
          int osMutationEpoch,
          bool osMutationActiveAtStart,
        })
        preflight;
        try {
          preflight = remainingPreflightTimeout != null
              ? await preflightFuture.timeout(remainingPreflightTimeout)
              : await preflightFuture;
        } on TimeoutException catch (e) {
          _logger.warning(
            'OS keychain retry preflight timed out (${e.runtimeType}); '
            'remaining on fallback store',
          );
          return false;
        }
        prefetchedRawOsEntries = preflight.entries;
        preflightOsMutationEpoch = preflight.osMutationEpoch;
        preflightOsMutationActiveAtStart = preflight.osMutationActiveAtStart;
        if (prefetchedRawOsEntries == null || (shouldAbort?.call() ?? false)) {
          return false;
        }
      }
    }

    final GenericStore<String>? keyChain = attachedKeyChain;
    final Set<String> mutatedDuringRetry = <String>{};
    void onCreate(StoreCreateEvent<String>? args) {
      if (args != null) {
        mutatedDuringRetry.add(args.key);
      }
    }

    void onUpdate(StoreUpdateEvent<String>? args) {
      if (args != null) {
        mutatedDuringRetry.add(args.key);
      }
    }

    void onDelete(StoreDeleteEvent<String>? args) {
      if (args != null) {
        mutatedDuringRetry.add(args.key);
      }
    }

    keyChain?.onCreate.subscribe(onCreate);
    keyChain?.onUpdate.subscribe(onUpdate);
    keyChain?.onDelete.subscribe(onDelete);
    final Map<String, String>? preRetryKeyChainData = keyChain == null
        ? null
        : Map<String, String>.from(keyChain.data);
    try {
      return await _synchronized(
        () => _retrySecureStorageLocked(
          trackedKeyChain: keyChain,
          preRetryKeyChainData: preRetryKeyChainData,
          mutatedKeyChainSubKeys: mutatedDuringRetry,
          shouldAbort: shouldAbort,
          prefetchedRawOsEntries: prefetchedRawOsEntries,
          preflightOsMutationEpoch: preflightOsMutationEpoch,
          preflightOsMutationActiveAtStart: preflightOsMutationActiveAtStart,
        ),
      );
    } finally {
      keyChain?.onCreate.unsubscribe(onCreate);
      keyChain?.onUpdate.unsubscribe(onUpdate);
      keyChain?.onDelete.unsubscribe(onDelete);
    }
  }

  Future<bool> _retrySecureStorageLocked({
    required GenericStore<String>? trackedKeyChain,
    required Map<String, String>? preRetryKeyChainData,
    required Set<String> mutatedKeyChainSubKeys,
    bool Function()? shouldAbort,
    Map<String, String>? prefetchedRawOsEntries,
    int? preflightOsMutationEpoch,
    bool preflightOsMutationActiveAtStart = false,
  }) async {
    if (shouldAbort?.call() ?? false) {
      return false;
    }
    if (!_initialized) {
      await _initLocked();
    }
    if (!_useFallbackStorage) {
      if (!_hasPendingFallbackCleanup) {
        return true;
      }
      return await _retryPendingFallbackCleanupLocked();
    }

    if (_isLegacyFallbackMarker || !_hasFallbackKeyManifest) {
      _logger.warning(
        'Cannot safely migrate legacy fallback store without key manifest; '
        'remaining on fallback store',
      );
      return false;
    }

    if (_inFlightOsMutations.isNotEmpty) {
      if (!await _awaitInFlightOsMutations(timeout: _secureStorageIoTimeout)) {
        _logger.warning(
          'Prior timed-out OS keychain mutation is still unsettled; '
          'deferring OS keychain cutover',
        );
        return false;
      }
      if (shouldAbort?.call() ?? false) {
        return false;
      }
    }

    // 1. Resolve every owned fallback entry AND any existing pending cleanup
    // manifest BEFORE mutating OS storage or deleting any fallback copy. If
    // any owned entry or existing cleanup manifest cannot be read, abort with
    // all fallback copies and recovery metadata intact.
    final Set<String> existingCleanupKeys = <String>{};
    if (_fallbackStorage.has(pendingFallbackCleanupKey)) {
      try {
        final List<String>? parsedExisting = _parseCleanupManifestKeys(
          _fallbackStorage.get(pendingFallbackCleanupKey),
        );
        if (parsedExisting == null) {
          _logger.warning(
            'Pending fallback cleanup manifest is malformed during OS '
            'keychain retry; aborting migration',
          );
          return false;
        }
        existingCleanupKeys.addAll(parsedExisting);
      } on Object catch (e) {
        _logger.warning(
          'Failed to read existing pending cleanup manifest during OS keychain '
          'retry (${e.runtimeType}); aborting migration',
        );
        return false;
      }
    }

    final Set<String> ownedKeys =
        <String>{..._ownedFallbackKeys, ..._map.keys.map(_removePrefix)}
          ..removeAll(_osOnlyReadOnlyKeys)
          ..remove(fallbackFlagKey)
          ..remove(pendingFallbackCleanupKey);

    final Map<String, Map<String, dynamic>> resolvedFallbackEntries =
        <String, Map<String, dynamic>>{};
    for (final String unprefixedKey in ownedKeys) {
      final String prefixedKey = _addPrefix(unprefixedKey);
      final Map<String, dynamic>? inMemory = _map[prefixedKey];
      if (inMemory != null) {
        final Map<String, String>? osOnlySubKeys = !_fallbackAuthoritative
            ? _osOnlyReadOnlySubKeys[unprefixedKey]
            : null;
        if (osOnlySubKeys != null && osOnlySubKeys.isNotEmpty) {
          final Map<String, dynamic> filtered = <String, dynamic>{
            for (final MapEntry<String, dynamic> subEntry in inMemory.entries)
              if (osOnlySubKeys[subEntry.key] != jsonEncode(subEntry.value))
                subEntry.key: subEntry.value,
          };
          if (filtered.isNotEmpty || _fallbackStorage.has(unprefixedKey)) {
            resolvedFallbackEntries[prefixedKey] = filtered;
          }
        } else {
          resolvedFallbackEntries[prefixedKey] = Map<String, dynamic>.from(
            inMemory,
          );
        }
        continue;
      }
      try {
        if (!_fallbackStorage.has(unprefixedKey)) {
          continue;
        }
        final Map<String, dynamic>? value = _fallbackStorage.get(unprefixedKey);
        if (value == null) {
          _logger.warning(
            'Owned fallback entry $unprefixedKey exists but returned null '
            'during OS keychain retry; aborting migration',
          );
          return false;
        }
        resolvedFallbackEntries[prefixedKey] = Map<String, dynamic>.from(value);
      } on Object catch (e) {
        _logger.warning(
          'Failed to read owned fallback entry $unprefixedKey during OS '
          'keychain retry (${e.runtimeType}); aborting migration',
        );
        return false;
      }
    }

    // 2. Probe OS keychain write/read/delete and snapshot existing OS entries
    // (reusing an unlocked preflight snapshot when no concurrent OS mutation
    // occurred).
    final String probeKey = '${storagePrefix}secure_store_probe';
    const String probeValue = 'ok';
    final Map<String, String> rawOsEntries;
    if (prefetchedRawOsEntries != null &&
        !preflightOsMutationActiveAtStart &&
        preflightOsMutationEpoch == _osMutationEpoch) {
      rawOsEntries = prefetchedRawOsEntries;
    } else {
      try {
        await _runBoundedOsMutation<void>(
          () => _secureStorage.write(key: probeKey, value: probeValue),
        );
        final String? readBack = await _secureStorage
            .read(key: probeKey)
            .timeout(_secureStorageIoTimeout);
        await _runBoundedOsMutation<void>(
          () => _secureStorage.delete(key: probeKey),
        );
        if (readBack != probeValue) {
          return false;
        }
        rawOsEntries = await _secureStorage.readAll().timeout(
          _secureStorageIoTimeout,
        );
      } on TimeoutException catch (e) {
        _logger.warning(
          'OS keychain retry probe timed out (${e.runtimeType}); '
          'remaining on fallback store',
        );
        return false;
      } on Object catch (e, s) {
        try {
          await _runBoundedOsMutation<void>(
            () => _secureStorage.delete(key: probeKey),
          );
        } on Object {
          // Best-effort cleanup of probe key.
        }
        _logger.warning(
          'User-initiated OS keychain retry failed; '
          'remaining on fallback store',
          e,
          s,
        );
        return false;
      }
    }

    if (shouldAbort?.call() ?? false) {
      return false;
    }

    // 3. Reconcile fallback state against existing OS keychain entries in
    // memory before mutating OS storage. Preserve unrelated OS entries outside
    // `storagePrefix`.
    final Set<String> ownedOsKeys = <String>{};
    final Map<String, Map<String, dynamic>> osDecodedEntries =
        <String, Map<String, dynamic>>{};
    final Set<String> undecodableOsKeys = <String>{};
    for (final MapEntry<String, String> entry in rawOsEntries.entries) {
      if (!entry.key.startsWith(storagePrefix) || entry.key == probeKey) {
        continue;
      }
      ownedOsKeys.add(entry.key);
      try {
        final dynamic decoded = jsonDecode(entry.value);
        if (decoded is Map<String, dynamic>) {
          osDecodedEntries[entry.key] = decoded;
        } else {
          undecodableOsKeys.add(entry.key);
        }
      } on Object catch (e) {
        _logger.warning(
          'Failed to decode OS secure storage entry ${entry.key} during retry '
          '(${e.runtimeType})',
        );
        undecodableOsKeys.add(entry.key);
      }
    }

    final Map<String, Map<String, dynamic>> reconciledMap;
    final Map<String, Map<String, dynamic>> osEntriesToWrite =
        <String, Map<String, dynamic>>{};
    final Set<String> osKeysToDelete = <String>{};
    final Set<String> nextTransientReplacedKeys = Set<String>.from(
      _transientReplacedKeys,
    );
    final Map<String, Set<String>> nextTransientRetrySubKeys = _cloneSubKeyMap(
      _transientRetryWrittenSubKeys,
    );

    if (_fallbackAuthoritative) {
      reconciledMap = <String, Map<String, dynamic>>{
        for (final MapEntry<String, Map<String, dynamic>> entry
            in resolvedFallbackEntries.entries)
          entry.key: Map<String, dynamic>.from(entry.value),
      };
      osEntriesToWrite.addAll(reconciledMap);
      for (final String osKey in ownedOsKeys) {
        if (!reconciledMap.containsKey(osKey)) {
          osKeysToDelete.add(osKey);
        }
      }
    } else {
      reconciledMap = <String, Map<String, dynamic>>{
        for (final MapEntry<String, Map<String, dynamic>> entry
            in osDecodedEntries.entries)
          entry.key: Map<String, dynamic>.from(entry.value),
      };
      if (_transientClearedAll) {
        osKeysToDelete.addAll(ownedOsKeys);
        reconciledMap.clear();
      } else {
        for (final String deletedKey in _transientDeletedKeys) {
          final String prefixedKey = _addPrefix(deletedKey);
          if (ownedOsKeys.contains(prefixedKey)) {
            osKeysToDelete.add(prefixedKey);
          }
          reconciledMap.remove(prefixedKey);
        }
        if (_unverifiedOsSurvivorSnapshots.isNotEmpty) {
          for (final MapEntry<String, Map<String, dynamic>> entry
              in _unverifiedOsSurvivorSnapshots.entries) {
            final String bucketKey = entry.key;
            if (_transientDeletedKeys.contains(bucketKey) ||
                nextTransientReplacedKeys.contains(bucketKey)) {
              continue;
            }
            final String prefixedKey = _addPrefix(bucketKey);
            final Map<String, dynamic> expectedSurvivors =
                _filterDeletedSubKeys(
                  entry.value,
                  _transientDeletedSubKeys[bucketKey],
                );
            final Map<String, dynamic>? currentOsBucket =
                reconciledMap[prefixedKey];
            if (undecodableOsKeys.contains(prefixedKey)) {
              // Earlier startup erasure failed with an unreadable verification
              // read or timeout and OS is now corrupt/truncated: heal OS
              // directly from the in-memory survivor snapshot (including an
              // empty map if every remaining survivor was later tombstoned)
              // without exposing secrets to plaintext fallback.
              undecodableOsKeys.remove(prefixedKey);
              final Map<String, dynamic> healed = Map<String, dynamic>.from(
                expectedSurvivors,
              );
              reconciledMap[prefixedKey] = healed;
              osEntriesToWrite[prefixedKey] = healed;
              osKeysToDelete.remove(prefixedKey);
            } else if (expectedSurvivors.isEmpty) {
              continue;
            } else if (currentOsBucket == null) {
              // Earlier startup erasure removed the OS bucket and its
              // verification read also failed: heal OS directly from the
              // surviving in-memory snapshot without plaintext exposure.
              final Map<String, dynamic> healed = Map<String, dynamic>.from(
                expectedSurvivors,
              );
              reconciledMap[prefixedKey] = healed;
              osEntriesToWrite[prefixedKey] = healed;
              osKeysToDelete.remove(prefixedKey);
            } else {
              bool addedAny = false;
              for (final MapEntry<String, dynamic> sub
                  in expectedSurvivors.entries) {
                if (!currentOsBucket.containsKey(sub.key)) {
                  currentOsBucket[sub.key] = sub.value;
                  addedAny = true;
                }
              }
              if (addedAny) {
                osEntriesToWrite[prefixedKey] = currentOsBucket;
                osKeysToDelete.remove(prefixedKey);
              }
            }
          }
        }
        for (final MapEntry<String, Set<String>> entry
            in _transientDeletedSubKeys.entries) {
          final String bucketKey = entry.key;
          if (_transientDeletedKeys.contains(bucketKey) ||
              nextTransientReplacedKeys.contains(bucketKey)) {
            continue;
          }
          final String prefixedKey = _addPrefix(bucketKey);
          if (undecodableOsKeys.contains(prefixedKey)) {
            _logger.warning(
              'Cannot safely prune deleted sub-keys from undecodable OS '
              'entry $bucketKey; aborting migration',
            );
            return false;
          }
          final Map<String, dynamic>? existingValue =
              reconciledMap[prefixedKey];
          if (existingValue == null) {
            continue;
          }
          bool removedAny = false;
          for (final String subKey in entry.value) {
            if (existingValue.remove(subKey) != null) {
              removedAny = true;
            }
          }
          if (removedAny) {
            osEntriesToWrite[prefixedKey] = existingValue;
            osKeysToDelete.remove(prefixedKey);
          }
        }
      }

      for (final MapEntry<String, Map<String, dynamic>> entry
          in resolvedFallbackEntries.entries) {
        final String prefixedKey = entry.key;
        final String unprefixedKey = _removePrefix(prefixedKey);
        final Map<String, dynamic> fallbackValue = _filterDeletedSubKeys(
          entry.value,
          _transientDeletedSubKeys[unprefixedKey],
        );
        if (undecodableOsKeys.contains(prefixedKey) &&
            !_transientClearedAll &&
            !_transientDeletedKeys.contains(unprefixedKey) &&
            !nextTransientReplacedKeys.contains(unprefixedKey)) {
          _logger.warning(
            'Cannot safely merge fallback entry $unprefixedKey with '
            'undecodable OS entry; aborting migration',
          );
          return false;
        }
        final Map<String, dynamic>? existingValue = reconciledMap[prefixedKey];
        if (existingValue == null ||
            nextTransientReplacedKeys.contains(unprefixedKey)) {
          final Map<String, dynamic> copy = Map<String, dynamic>.from(
            fallbackValue,
          );
          reconciledMap[prefixedKey] = copy;
          osEntriesToWrite[prefixedKey] = copy;
          osKeysToDelete.remove(prefixedKey);
          if (!ownedOsKeys.contains(prefixedKey)) {
            // Record full-bucket fallback ownership before writing to OS so an
            // interrupted retry cannot turn this bucket into an authoritative
            // OS merge input on a later retry.
            nextTransientReplacedKeys.add(unprefixedKey);
          }
        } else {
          final Map<String, dynamic> merged = Map<String, dynamic>.from(
            existingValue,
          );
          final Set<String> priorRetrySubKeys =
              nextTransientRetrySubKeys[unprefixedKey] ?? <String>{};
          final Set<String> updatedRetrySubKeys = Set<String>.from(
            priorRetrySubKeys,
          );
          bool changedEntries = false;
          for (final MapEntry<String, dynamic> subEntry
              in fallbackValue.entries) {
            if (!merged.containsKey(subEntry.key)) {
              merged[subEntry.key] = subEntry.value;
              updatedRetrySubKeys.add(subEntry.key);
              changedEntries = true;
            } else if (priorRetrySubKeys.contains(subEntry.key)) {
              if (jsonEncode(merged[subEntry.key]) !=
                  jsonEncode(subEntry.value)) {
                merged[subEntry.key] = subEntry.value;
                changedEntries = true;
              }
            }
          }
          for (final String staleSubKey in List<String>.from(
            priorRetrySubKeys,
          )) {
            if (!fallbackValue.containsKey(staleSubKey) &&
                !(_osOnlyReadOnlySubKeys[unprefixedKey]?.containsKey(
                      staleSubKey,
                    ) ??
                    false) &&
                merged.containsKey(staleSubKey)) {
              merged.remove(staleSubKey);
              changedEntries = true;
            }
          }
          if (updatedRetrySubKeys.isNotEmpty) {
            nextTransientRetrySubKeys[unprefixedKey] = updatedRetrySubKeys;
          }
          if (changedEntries) {
            reconciledMap[prefixedKey] = merged;
            osEntriesToWrite[prefixedKey] = merged;
          }
        }
      }

      if (shouldAbort?.call() ?? false) {
        return false;
      }

      // Persist write-ahead retry ownership metadata into fallbackFlagKey
      // BEFORE mutating OS storage so if the process exits after an OS write
      // and before fallbackFlagKey is deleted, a later fallback write to those
      // sub-keys still wins over the unacknowledged OS write.
      final bool intentChanged =
          nextTransientReplacedKeys.length != _transientReplacedKeys.length ||
          !nextTransientReplacedKeys.containsAll(_transientReplacedKeys) ||
          !_subKeyMapsEqual(
            nextTransientRetrySubKeys,
            _transientRetryWrittenSubKeys,
          );
      if (intentChanged && osEntriesToWrite.isNotEmpty) {
        try {
          await _persistFallbackFlag(
            ownedKeys,
            authoritative: false,
            deletedKeys: _transientDeletedKeys,
            replacedKeys: nextTransientReplacedKeys,
            retryWrittenSubKeys: nextTransientRetrySubKeys,
            deletedSubKeys: _transientDeletedSubKeys,
            clearedAll: _transientClearedAll,
          );
          _fallbackPersisted = true;
          _transientReplacedKeys
            ..clear()
            ..addAll(nextTransientReplacedKeys);
          _transientRetryWrittenSubKeys
            ..clear()
            ..addAll(_cloneSubKeyMap(nextTransientRetrySubKeys));
        } on Object catch (e, s) {
          _logger.warning(
            'Failed to persist retry write-ahead intent before OS keychain '
            'migration; aborting migration',
            e,
            s,
          );
          return false;
        }
      }
    }

    if (shouldAbort?.call() ?? false) {
      return false;
    }

    // 4. Write & verify all reconciled OS entries FIRST, then apply & verify
    // OS deletes. On any failure or concurrent reset cancellation, stop
    // starting further OS operations and roll back partial OS changes to the
    // pre-retry snapshot so earlier OS buckets are never left destructively
    // overwritten.
    final List<String> writtenOsKeys = <String>[];
    final List<String> deletedOsKeys = <String>[];

    Future<void> rollbackOsChanges() async {
      try {
        for (final String key in deletedOsKeys.reversed) {
          final String? original = rawOsEntries[key];
          if (original != null) {
            try {
              await _runBoundedOsMutation<void>(
                () => _secureStorage.write(key: key, value: original),
              );
            } on TimeoutException {
              // Keychain is blocked on an unanswered prompt; stop rolling back
              // so _mutationQueue is released promptly.
              return;
            } on Object {
              // Best-effort OS rollback.
            }
          }
        }
        for (final String key in writtenOsKeys.reversed) {
          final String? original = rawOsEntries[key];
          try {
            if (original != null) {
              await _runBoundedOsMutation<void>(
                () => _secureStorage.write(key: key, value: original),
              );
            } else {
              await _runBoundedOsMutation<void>(
                () => _secureStorage.delete(key: key),
              );
            }
          } on TimeoutException {
            return;
          } on Object {
            // Best-effort OS rollback.
          }
        }
      } finally {
        _osMutationEpoch++;
      }
    }

    final Set<String> keysToClean =
        <String>{
            ...ownedKeys,
            ..._pendingFallbackCleanupKeys,
            ...existingCleanupKeys,
          }
          ..remove(fallbackFlagKey)
          ..remove(pendingFallbackCleanupKey);

    bool persistedCleanupMarker = false;
    _activeOsMutations++;
    _osMutationEpoch++;
    try {
      try {
        for (final MapEntry<String, Map<String, dynamic>> entry
            in osEntriesToWrite.entries) {
          if (shouldAbort?.call() ?? false) {
            await rollbackOsChanges();
            return false;
          }
          final String encoded = jsonEncode(entry.value);
          await _runBoundedOsMutation<void>(
            () => _secureStorage.write(key: entry.key, value: encoded),
          );
          writtenOsKeys.add(entry.key);
          if (shouldAbort?.call() ?? false) {
            await rollbackOsChanges();
            return false;
          }
          final String? verified = await _secureStorage
              .read(key: entry.key)
              .timeout(_secureStorageIoTimeout);
          if (verified != encoded || (shouldAbort?.call() ?? false)) {
            await rollbackOsChanges();
            return false;
          }
        }
        for (final String prefixedKey in osKeysToDelete) {
          if (shouldAbort?.call() ?? false) {
            await rollbackOsChanges();
            return false;
          }
          await _runBoundedOsMutation<void>(
            () => _secureStorage.delete(key: prefixedKey),
          );
          deletedOsKeys.add(prefixedKey);
          if (shouldAbort?.call() ?? false) {
            await rollbackOsChanges();
            return false;
          }
          if (await _secureStorage
                      .read(key: prefixedKey)
                      .timeout(_secureStorageIoTimeout) !=
                  null ||
              (shouldAbort?.call() ?? false)) {
            await rollbackOsChanges();
            return false;
          }
        }
      } on TimeoutException catch (e) {
        // Do not wait on rollback after an OS keychain timeout: the keychain
        // is likely blocked on an unanswered ACL prompt, and write-ahead
        // replacedKeys/retrySubKeys/deletedSubKeys metadata already makes
        // partial OS mutations crash-equivalent for subsequent retries.
        _osMutationEpoch++;
        _logger.warning(
          'OS keychain retry timed out (${e.runtimeType}); '
          'remaining on fallback store',
        );
        return false;
      } on Object catch (e, s) {
        await rollbackOsChanges();
        _logger.warning(
          'User-initiated OS keychain retry failed; '
          'remaining on fallback store',
          e,
          s,
        );
        return false;
      }
      _osMutationEpoch++;

      // 5. Persist the cleanup manifest BEFORE retiring fallbackFlagKey so a
      // crash before plaintext deletion completes never orphans plaintext
      // copies. If cancelled, or if persisting the manifest or deleting
      // fallbackFlagKey fails, roll back provisional OS changes and remain on
      // fallback storage.
      if (shouldAbort?.call() ?? false) {
        await rollbackOsChanges();
        return false;
      }

      if (keysToClean.isNotEmpty) {
        try {
          await _persistPendingFallbackCleanup(keysToClean);
          persistedCleanupMarker = true;
        } on Object catch (e, s) {
          await rollbackOsChanges();
          _logger.warning(
            'Failed to persist pending fallback cleanup manifest before '
            'retiring fallback marker; rolled back OS migration',
            e,
            s,
          );
          return false;
        }
      }

      if (shouldAbort?.call() ?? false) {
        await rollbackOsChanges();
        if (persistedCleanupMarker) {
          try {
            if (existingCleanupKeys.isEmpty) {
              await _deleteFallbackEntryPersistently(pendingFallbackCleanupKey);
            } else {
              await _persistPendingFallbackCleanup(existingCleanupKeys);
            }
          } on Object {
            // Best-effort restore of previous cleanup manifest state.
          }
        }
        return false;
      }

      try {
        if (_fallbackPersisted ||
            _fallbackAuthorityUncertain ||
            _pendingFlagRetirement ||
            _fallbackStorage.has(fallbackFlagKey)) {
          await _deleteFallbackEntryPersistently(fallbackFlagKey);
          _fallbackAuthorityUncertain = false;
          _pendingFlagRetirement = false;
        }
      } on Object catch (e, s) {
        // Removing fallbackFlagKey failed. On Linux/Windows SharedPreferences,
        // remove() can evict fallbackFlagKey from its in-memory cache even when
        // returning false, and a subsequent preference write would flush that
        // missing flag to disk. Preserve the verified OS copy and do NOT touch
        // pendingFallbackCleanupKey until fallback authority is durably
        // restored on disk.
        bool fallbackAuthorityRestored = false;
        try {
          await _persistFallbackFlag(
            ownedKeys,
            authoritative: _fallbackAuthoritative,
            deletedKeys: _transientDeletedKeys,
            replacedKeys: _transientReplacedKeys,
            retryWrittenSubKeys: _transientRetryWrittenSubKeys,
            deletedSubKeys: _transientDeletedSubKeys,
            clearedAll: _transientClearedAll,
          );
          _fallbackPersisted = true;
          _fallbackAuthorityUncertain = false;
          fallbackAuthorityRestored = true;
        } on Object catch (restoreError) {
          _fallbackAuthorityUncertain = true;
          if (persistedCleanupMarker) {
            _hasPendingCleanupMarker = true;
            _pendingFallbackCleanupKeys
              ..clear()
              ..addAll(keysToClean);
          }
          _logger.warning(
            'Failed to restore fallback marker after marker removal failed '
            '(${restoreError.runtimeType}); preserving verified OS keychain '
            'copy',
          );
        }

        if (fallbackAuthorityRestored) {
          await rollbackOsChanges();
          if (persistedCleanupMarker) {
            try {
              if (existingCleanupKeys.isEmpty) {
                await _deleteFallbackEntryPersistently(
                  pendingFallbackCleanupKey,
                );
              } else {
                await _persistPendingFallbackCleanup(existingCleanupKeys);
              }
            } on Object {
              // Best-effort restore of previous cleanup manifest state.
            }
          }
        }
        _logger.warning(
          'Migrated entries to OS keychain but failed clearing fallback marker',
          e,
          s,
        );
        _syncFallbackNotifier();
        return false;
      }
    } finally {
      _activeOsMutations--;
    }

    // OS keychain is now authoritative. Update in-memory state and refresh any
    // attached Reown Crypto GenericStore cache immediately so live reads and
    // subsequent writes observe merged OS keys without a restart.
    _map
      ..clear()
      ..addAll(reconciledMap);
    _uncertainOsKeys.clear();
    _uncertainOsSubKeyDeletions.clear();
    _useFallbackStorage = false;
    _fallbackPersisted = false;
    _fallbackAuthorityUncertain = false;
    _pendingFlagRetirement = false;
    _fallbackAuthoritative = false;
    _hasFallbackKeyManifest = false;
    _isLegacyFallbackMarker = false;
    _transientClearedAll = false;
    _ownedFallbackKeys.clear();
    _osOnlyReadOnlyKeys.clear();
    _osOnlyReadOnlySubKeys.clear();
    _unverifiedOsSurvivorSnapshots.clear();
    _transientDeletedKeys.clear();
    _transientReplacedKeys.clear();
    _transientRetryWrittenSubKeys.clear();
    _transientDeletedSubKeys.clear();
    _refreshAttachedKeyChain(
      trackedKeyChain: trackedKeyChain,
      preRetryKeyChainData: preRetryKeyChainData,
      mutatedKeyChainSubKeys: mutatedKeyChainSubKeys,
    );

    final Set<String> failedCleanupKeys = <String>{};
    for (final String unprefixedKey in keysToClean) {
      try {
        await _deleteFallbackEntryPersistently(unprefixedKey);
      } on Object catch (e, s) {
        _logger.warning(
          'Failed to delete plaintext fallback copy for $unprefixedKey after '
          'OS keychain migration',
          e,
          s,
        );
        failedCleanupKeys.add(unprefixedKey);
      }
    }

    _pendingFallbackCleanupKeys
      ..clear()
      ..addAll(failedCleanupKeys);

    if (failedCleanupKeys.isNotEmpty) {
      try {
        await _persistPendingFallbackCleanup(failedCleanupKeys);
        _hasPendingCleanupMarker = true;
      } on Object catch (e, s) {
        _hasPendingCleanupMarker = persistedCleanupMarker;
        _logger.warning(
          'Failed to update pending fallback cleanup manifest after partial '
          'cleanup',
          e,
          s,
        );
      }
      _syncFallbackNotifier();
      return false;
    }

    if (persistedCleanupMarker ||
        _hasPendingCleanupMarker ||
        _fallbackStorage.has(pendingFallbackCleanupKey)) {
      try {
        await _deleteFallbackEntryPersistently(pendingFallbackCleanupKey);
        _hasPendingCleanupMarker = false;
      } on Object catch (e, s) {
        _hasPendingCleanupMarker = true;
        _logger.warning(
          'Deleted plaintext fallback copies but failed clearing pending '
          'cleanup marker',
          e,
          s,
        );
        _syncFallbackNotifier();
        return false;
      }
    }

    _syncFallbackNotifier();
    _logger.info(
      'Migrated WalletConnect secure store entries back to OS keychain',
    );
    return true;
  }

  Future<bool> _retryPendingFallbackCleanupLocked() async {
    if (_fallbackAuthorityUncertain || _pendingFlagRetirement) {
      // A prior marker write or retirement failed on Linux; resolve marker
      // authority before deleting any staged plaintext copies.
      try {
        await _deleteFallbackEntryPersistently(fallbackFlagKey);
        _fallbackAuthorityUncertain = false;
        _pendingFlagRetirement = false;
      } on Object catch (e, s) {
        _logger.warning(
          'Failed to resolve fallback marker before pending plaintext cleanup',
          e,
          s,
        );
        _syncFallbackNotifier();
        return false;
      }
    }

    if (_fallbackStorage.has(pendingFallbackCleanupKey)) {
      try {
        final List<String>? parsedKeys = _parseCleanupManifestKeys(
          _fallbackStorage.get(pendingFallbackCleanupKey),
        );
        if (parsedKeys == null) {
          _logger.warning(
            'Pending fallback cleanup manifest is malformed; keeping retry '
            'available',
          );
          _hasPendingCleanupMarker = true;
          _syncFallbackNotifier();
          return false;
        }
        _pendingFallbackCleanupKeys.addAll(parsedKeys);
      } on Object catch (e) {
        _logger.warning(
          'Failed to read pending fallback cleanup manifest (${e.runtimeType})',
        );
        _hasPendingCleanupMarker = true;
        _syncFallbackNotifier();
        return false;
      }
    }

    final Set<String> remaining = <String>{};
    for (final String key in List<String>.from(_pendingFallbackCleanupKeys)) {
      if (key == fallbackFlagKey || key == pendingFallbackCleanupKey) {
        continue;
      }
      try {
        await _deleteFallbackEntryPersistently(key);
      } on Object catch (e, s) {
        _logger.warning(
          'Retry deleting plaintext fallback copy for $key failed',
          e,
          s,
        );
        remaining.add(key);
      }
    }

    _pendingFallbackCleanupKeys
      ..clear()
      ..addAll(remaining);

    if (remaining.isNotEmpty) {
      try {
        await _persistPendingFallbackCleanup(remaining);
        _hasPendingCleanupMarker = true;
      } on Object catch (e, s) {
        _logger.warning(
          'Failed to update pending fallback cleanup manifest',
          e,
          s,
        );
      }
      _syncFallbackNotifier();
      return false;
    }

    if (_hasPendingCleanupMarker ||
        _fallbackStorage.has(pendingFallbackCleanupKey)) {
      try {
        await _deleteFallbackEntryPersistently(pendingFallbackCleanupKey);
        _hasPendingCleanupMarker = false;
      } on Object catch (e, s) {
        _hasPendingCleanupMarker = true;
        _logger.warning(
          'Failed to clear pending fallback cleanup manifest',
          e,
          s,
        );
        _syncFallbackNotifier();
        return false;
      }
    }

    _syncFallbackNotifier();
    _logger.info('Completed pending WalletConnect plaintext fallback cleanup');
    return true;
  }

  Future<void> _reconcilePendingFallbackCleanupOnInitLocked() async {
    if (!_fallbackStorage.has(pendingFallbackCleanupKey)) {
      return;
    }
    _hasPendingCleanupMarker = true;
    try {
      final List<String>? pendingKeys = _parseCleanupManifestKeys(
        _fallbackStorage.get(pendingFallbackCleanupKey),
      );
      if (pendingKeys == null) {
        _logger.warning(
          'Pending fallback cleanup manifest is malformed during init; '
          'keeping fallback warning active',
        );
        return;
      }
      _pendingFallbackCleanupKeys
        ..clear()
        ..addAll(pendingKeys);
      await _retryPendingFallbackCleanupLocked();
    } on Object catch (e) {
      _logger.warning(
        'Failed to load pending fallback cleanup manifest during init '
        '(${e.runtimeType})',
      );
    }
  }

  Future<void> _persistPendingFallbackCleanup(Set<String> pendingKeys) async {
    final List<String> sortedKeys = pendingKeys.toList()..sort();
    await _setFallbackEntryPersistently(
      pendingFallbackCleanupKey,
      <String, dynamic>{_fallbackKeysField: sortedKeys},
    );
  }

  @override
  Map<String, Map<String, dynamic>> get map => _map;

  @override
  List<String> get keys => _map.keys.toList();

  @override
  List<Map<String, dynamic>> get values => _map.values.toList();

  @override
  String get storagePrefix => ReownConstants.CORE_STORAGE_PREFIX;

  /// Serializes async store mutations so concurrent `set`, `update`, `delete`,
  /// `deleteAll`, and fallback migrations cannot interleave stale snapshots.
  Future<T> _synchronized<T>(Future<T> Function() action) {
    final Completer<T> completer = Completer<T>();
    _mutationQueue = _mutationQueue.then((_) async {
      try {
        completer.complete(await action());
      } on Object catch (e, s) {
        completer.completeError(e, s);
      }
    });
    return completer.future;
  }

  @override
  Future<void> init() => _synchronized(_initLocked);

  Future<void> _initLocked() async {
    if (_initialized) {
      return;
    }

    Map<String, dynamic>? existingFlag;
    if (_fallbackStorage.has(fallbackFlagKey)) {
      try {
        existingFlag = _fallbackStorage.get(fallbackFlagKey);
      } on Object catch (e, s) {
        _logger.warning(
          'Fallback storage marker exists but could not be read',
          e,
          s,
        );
        rethrow;
      }
      if (existingFlag == null) {
        throw StateError('Fallback storage marker exists but returned null');
      }
    } else if (_pendingFlagRetirement) {
      // A prior startup attempt reconciled the OS keychain (e.g. verified a
      // clearedAll reset) and failed removing fallbackFlagKey on Linux, which
      // can evict the key from the preferences cache while leaving it on disk.
      // Require checked removal before accepting new OS writes.
      await _deleteFallbackEntryPersistently(fallbackFlagKey);
      _pendingFlagRetirement = false;
    }

    // Legacy markers written without an `authoritative` field are treated as
    // authoritative to preserve stickiness across upgrades.
    final bool hasAuthoritativeFlag =
        existingFlag != null &&
        ((existingFlag[_fallbackAuthoritativeField] as bool?) ?? true);

    if (hasAuthoritativeFlag) {
      _useFallbackStorage = true;
      _fallbackPersisted = true;
      _fallbackAuthoritative = true;
      await _restoreFromFallback(flagData: existingFlag);
      _initialized = true;
      _syncFallbackNotifier();
      return;
    }

    bool secureReadSucceeded = false;
    _skipAutomaticPostInitRecovery = false;
    ({Map<String, String> rawOsEntries, Set<String> undecodableOsKeys})
    initOsSnapshot = (
      rawOsEntries: const <String, String>{},
      undecodableOsKeys: const <String>{},
    );
    try {
      initOsSnapshot = await _restoreFromSecureStorage();
      secureReadSucceeded = true;
    } on Object catch (e) {
      // Do not mark fallback authoritative on a startup read failure: even if
      // Reown's GenericStore initializes empty metadata during this session,
      // the next launch must still retry the OS keychain so existing keys are
      // recovered once the keychain is unlocked/available again (or once a
      // future macOS build is code-signed with Data Protection entitlements).
      final bool unentitledWithEncryptedLocal =
          fallbackIsEncrypted &&
          MacOsKeychainFallbackSecureStorage.isMissingEntitlementError(e);
      if (unentitledWithEncryptedLocal ||
          MacOsKeychainFallbackSecureStorage.isUserCanceledError(e) ||
          e is TimeoutException ||
          e is PendingOsPurgeBlockedException) {
        _skipAutomaticPostInitRecovery = true;
      }
      if (unentitledWithEncryptedLocal) {
        _logger.info(
          'OS Data Protection Keychain unentitled; using encrypted local '
          'WalletConnect storage (${_fallbackStorage.runtimeType})',
        );
      } else {
        _logger.warning(
          'Secure storage init/restore failed, using non-authoritative '
          'fallback (${_fallbackStorage.runtimeType})',
          e,
        );
      }
      _useFallbackStorage = true;
      _fallbackAuthoritative = false;
      if (existingFlag != null) {
        _fallbackPersisted = true;
        await _restoreFromFallback(flagData: existingFlag);
      } else {
        _fallbackPersisted = false;
        _hasFallbackKeyManifest = true;
      }
    }

    bool reconciledTransientOnInit = false;
    if (secureReadSucceeded && existingFlag != null) {
      final List<String> transientKeys = _extractStringListField(
        existingFlag,
        _fallbackKeysField,
      );
      final List<String> deletedKeys = _extractStringListField(
        existingFlag,
        _fallbackDeletedKeysField,
      );
      final List<String> replacedKeys = _extractStringListField(
        existingFlag,
        _fallbackReplacedKeysField,
      );
      final Map<String, Set<String>> retryWrittenSubKeys =
          _extractSubKeyMapField(existingFlag, _fallbackRetrySubKeysField);
      final Map<String, Set<String>> deletedSubKeys = _extractSubKeyMapField(
        existingFlag,
        _fallbackDeletedSubKeysField,
      );
      final bool clearedAll =
          (existingFlag[_fallbackClearedAllField] as bool?) ?? false;
      final bool hasTargetedUndecodableOsEntry =
          initOsSnapshot.undecodableOsKeys.isNotEmpty &&
          (deletedSubKeys.keys.any(
                (String k) =>
                    initOsSnapshot.undecodableOsKeys.contains(_addPrefix(k)),
              ) ||
              transientKeys.any(
                (String k) =>
                    initOsSnapshot.undecodableOsKeys.contains(_addPrefix(k)),
              ));
      final bool keychainHadEntries =
          _map.isNotEmpty || hasTargetedUndecodableOsEntry;

      if (keychainHadEntries ||
          clearedAll ||
          deletedKeys.isNotEmpty ||
          replacedKeys.isNotEmpty ||
          retryWrittenSubKeys.isNotEmpty) {
        await _reconcileTransientFallbackIntoSecureStorage(
          existingFlag: existingFlag,
          transientKeys: transientKeys,
          deletedKeys: deletedKeys,
          replacedKeys: replacedKeys,
          retryWrittenSubKeys: retryWrittenSubKeys,
          deletedSubKeys: deletedSubKeys,
          clearedAll: clearedAll,
          rawOsEntries: initOsSnapshot.rawOsEntries,
          undecodableOsKeys: initOsSnapshot.undecodableOsKeys,
        );
        reconciledTransientOnInit = true;
      } else if (transientKeys.isNotEmpty) {
        // Keychain succeeded empty while a prior transient fallback holds
        // persisted data (e.g., first launch failed readAll and wrote new
        // session keys): restore those fallback entries instead of dropping
        // them, while keeping `authoritative: false` unless writes fail.
        _useFallbackStorage = true;
        _fallbackPersisted = true;
        _fallbackAuthoritative = false;
        await _restoreFromFallback(flagData: existingFlag);
      } else {
        await _clearTransientFallbackData(
          transientKeys,
          rethrowOnMarkerDeleteFailure: false,
        );
      }
    }

    if (secureReadSucceeded &&
        !_useFallbackStorage &&
        !reconciledTransientOnInit) {
      await _reconcilePendingFallbackCleanupOnInitLocked();
    }

    _initialized = true;
    _syncFallbackNotifier();
  }

  @override
  Map<String, dynamic>? get(String key) {
    _checkInitialized();

    final String keyWithPrefix = _addPrefix(key);
    if (_map.containsKey(keyWithPrefix)) {
      return _map[keyWithPrefix];
    }

    // SharedPrefsStores populates its in-memory map lazily on get(), so on a
    // cold relaunch its .keys getter can be empty even though the entry exists
    // in SharedPreferences. Only read keys owned by this store (or legacy
    // pre-manifest entries when upgrading from an older fallback flag).
    if (_canLazyReadFromFallback(key) && _fallbackStorage.has(key)) {
      final Map<String, dynamic>? value = _fallbackStorage.get(key);
      if (value != null) {
        _ownedFallbackKeys.add(key);
        _map[keyWithPrefix] = value;
      }
      return value;
    }

    return null;
  }

  @override
  bool has(String key) {
    _checkInitialized();

    final String keyWithPrefix = _addPrefix(key);
    if (_map.containsKey(keyWithPrefix)) {
      return true;
    }

    return _canLazyReadFromFallback(key) && _fallbackStorage.has(key);
  }

  @override
  List<Map<String, dynamic>> getAll() {
    _checkInitialized();
    return values;
  }

  @override
  Future<void> set(String key, Map<String, dynamic> value) {
    _checkInitialized();
    return _synchronized(() => _persistEntryLocked(key, value));
  }

  @override
  Future<void> update(String key, Map<String, dynamic> value) {
    _checkInitialized();
    return _synchronized(() async {
      if (!has(key)) {
        // ReownCoreError does not implement Error/Exception upstream.
        // ignore: only_throw_errors
        throw Errors.getInternalError(Errors.NO_MATCHING_KEY);
      }
      await _persistEntryLocked(key, value);
    });
  }

  Future<void> _ensureFallbackAuthorityBeforeMutation() async {
    if (!_fallbackAuthorityUncertain || _isLegacyFallbackMarker) {
      return;
    }
    await _persistFallbackFlag(
      _ownedFallbackKeys,
      authoritative: _fallbackAuthoritative,
      deletedKeys: _transientDeletedKeys,
      replacedKeys: _transientReplacedKeys,
      retryWrittenSubKeys: _transientRetryWrittenSubKeys,
      deletedSubKeys: _transientDeletedSubKeys,
      clearedAll: _transientClearedAll,
    );
    _fallbackPersisted = true;
    _fallbackAuthorityUncertain = false;
    _hasFallbackKeyManifest = true;
  }

  Future<void> _persistEntryLocked(
    String key,
    Map<String, dynamic> value,
  ) async {
    final String keyWithPrefix = _addPrefix(key);

    if (_useFallbackStorage) {
      await _ensureFallbackAuthorityBeforeMutation();
      final Map<String, String>? existingOsOnlySubKeys = !_fallbackAuthoritative
          ? _osOnlyReadOnlySubKeys[key]
          : null;
      final Map<String, dynamic> fallbackValueToPersist;
      final Map<String, String> remainingOsOnlySubKeys = <String, String>{};
      final Set<String> modifiedOsSubKeys = <String>{};
      if (existingOsOnlySubKeys != null && existingOsOnlySubKeys.isNotEmpty) {
        fallbackValueToPersist = <String, dynamic>{};
        for (final MapEntry<String, dynamic> subEntry in value.entries) {
          final String? osEncoded = existingOsOnlySubKeys[subEntry.key];
          if (osEncoded != null && jsonEncode(subEntry.value) == osEncoded) {
            remainingOsOnlySubKeys[subEntry.key] = osEncoded;
          } else {
            fallbackValueToPersist[subEntry.key] = subEntry.value;
            if (osEncoded != null) {
              modifiedOsSubKeys.add(subEntry.key);
            }
          }
        }
        for (final MapEntry<String, String> osEntry
            in existingOsOnlySubKeys.entries) {
          if (!value.containsKey(osEntry.key)) {
            remainingOsOnlySubKeys[osEntry.key] = osEntry.value;
          }
        }
        if (fallbackValueToPersist.isEmpty &&
            modifiedOsSubKeys.isEmpty &&
            !_ownedFallbackKeys.contains(key)) {
          // Only unchanged OS-only sub-keys are present for an OS-only bucket:
          // keep them readable in memory without copying them to plaintext.
          _map[keyWithPrefix] = Map<String, dynamic>.from(value);
          return;
        }
      } else {
        fallbackValueToPersist = value;
      }

      final bool isNewFallbackBucket =
          !_isLegacyFallbackMarker &&
          key != fallbackFlagKey &&
          key != pendingFallbackCleanupKey &&
          !_ownedFallbackKeys.contains(key);

      // Persist explicit cleanup ownership BEFORE writing a new plaintext
      // bucket so a failed fallbackFlagKey update cannot leave an untracked
      // transport key on disk across restarts.
      bool persistedPreWriteCleanup = false;
      if (isNewFallbackBucket) {
        final Set<String> existingCleanupKeys = <String>{};
        if (_fallbackStorage.has(pendingFallbackCleanupKey)) {
          final List<String>? parsedExisting = _parseCleanupManifestKeys(
            _fallbackStorage.get(pendingFallbackCleanupKey),
          );
          if (parsedExisting == null) {
            throw StateError(
              'Pending fallback cleanup manifest is malformed before writing '
              'new fallback key $key',
            );
          }
          existingCleanupKeys.addAll(parsedExisting);
        }
        final Set<String> preWriteKeys = <String>{
          ...existingCleanupKeys,
          ..._pendingFallbackCleanupKeys,
          key,
        };
        await _persistPendingFallbackCleanup(preWriteKeys);
        _pendingFallbackCleanupKeys
          ..clear()
          ..addAll(preWriteKeys);
        _hasPendingCleanupMarker = true;
        persistedPreWriteCleanup = true;
      }

      // Before writing a partial plaintext bucket that intentionally omits
      // unchanged OS-only sub-keys (including any OS-only sub-keys omitted
      // from `value`, since non-authoritative `set()` never deletes OS-only
      // keys without an explicit tombstone in `deletedSubKeys`), drop those
      // OS-only sub-keys from `retrySubKeys` and clear any full-bucket
      // `replacedKeys` flag for `key` on disk first so neither in-process
      // retry nor a subsequent cold restart replays the partial payload as a
      // full-bucket replacement or misinterprets omitted keys as deletions.
      if (!_isLegacyFallbackMarker &&
          !_fallbackAuthoritative &&
          remainingOsOnlySubKeys.isNotEmpty) {
        final Map<String, Set<String>> preWriteRetrySubKeys = _cloneSubKeyMap(
          _transientRetryWrittenSubKeys,
        );
        final Set<String> preWriteReplacedKeys = Set<String>.from(
          _transientReplacedKeys,
        );
        final bool prunedReplacedKey = preWriteReplacedKeys.remove(key);
        bool prunedAnyRetry = false;
        final Set<String>? preWriteBucketRetry = preWriteRetrySubKeys[key];
        if (preWriteBucketRetry != null) {
          for (final String osOnlySubKey in remainingOsOnlySubKeys.keys) {
            if (preWriteBucketRetry.remove(osOnlySubKey)) {
              prunedAnyRetry = true;
            }
          }
          if (preWriteBucketRetry.isEmpty) {
            preWriteRetrySubKeys.remove(key);
          }
        }
        if (prunedAnyRetry || prunedReplacedKey) {
          await _persistFallbackFlag(
            _ownedFallbackKeys,
            authoritative: false,
            deletedKeys: _transientDeletedKeys,
            replacedKeys: preWriteReplacedKeys,
            retryWrittenSubKeys: preWriteRetrySubKeys,
            deletedSubKeys: _transientDeletedSubKeys,
            clearedAll: _transientClearedAll,
          );
          _fallbackPersisted = true;
          _hasFallbackKeyManifest = true;
          _transientReplacedKeys
            ..clear()
            ..addAll(preWriteReplacedKeys);
          _transientRetryWrittenSubKeys
            ..clear()
            ..addAll(preWriteRetrySubKeys);
        }
      }

      // Use checked set() rather than update() so a cold SharedPrefsStores
      // instance persists cleanly and failed disk writes fail closed. Never
      // write unchanged OS-only sub-keys into plaintext fallback storage.
      await _setFallbackEntryPersistently(key, fallbackValueToPersist);

      final Set<String> nextOwnedKeys = Set<String>.from(_ownedFallbackKeys)
        ..add(key);
      final bool recreatedAfterDeletion =
          !_fallbackAuthoritative && _transientDeletedKeys.contains(key);
      final Set<String> nextDeletedKeys = Set<String>.from(
        _transientDeletedKeys,
      )..remove(key);
      final Set<String> nextReplacedKeys = Set<String>.from(
        _transientReplacedKeys,
      );
      if (recreatedAfterDeletion && remainingOsOnlySubKeys.isEmpty) {
        nextReplacedKeys.add(key);
      }
      final Map<String, Set<String>> nextRetrySubKeys = _cloneSubKeyMap(
        _transientRetryWrittenSubKeys,
      );
      bool retrySubKeysChanged = false;
      if (!_fallbackAuthoritative && modifiedOsSubKeys.isNotEmpty) {
        final Set<String> bucketRetry = nextRetrySubKeys.putIfAbsent(
          key,
          () => <String>{},
        );
        for (final String modifiedSubKey in modifiedOsSubKeys) {
          if (bucketRetry.add(modifiedSubKey)) {
            retrySubKeysChanged = true;
          }
        }
      }
      final Map<String, Set<String>> nextDeletedSubKeys = _cloneSubKeyMap(
        _transientDeletedSubKeys,
      );
      bool deletedSubKeysChanged = false;
      final Set<String>? bucketDeletedSubKeys = nextDeletedSubKeys[key];
      if (!_fallbackAuthoritative && bucketDeletedSubKeys != null) {
        for (final String writtenSubKey in fallbackValueToPersist.keys) {
          if (bucketDeletedSubKeys.remove(writtenSubKey)) {
            deletedSubKeysChanged = true;
            // Ensure a recreated sub-key overwrites any stale OS copy during
            // non-authoritative reconciliation merge.
            if (nextRetrySubKeys
                .putIfAbsent(key, () => <String>{})
                .add(writtenSubKey)) {
              retrySubKeysChanged = true;
            }
          }
        }
        if (bucketDeletedSubKeys.isEmpty) {
          nextDeletedSubKeys.remove(key);
        }
      }

      if (!_isLegacyFallbackMarker) {
        final bool needsFlagWrite =
            !_fallbackPersisted ||
            !_hasFallbackKeyManifest ||
            !_ownedFallbackKeys.contains(key) ||
            _transientDeletedKeys.contains(key) ||
            nextReplacedKeys.length != _transientReplacedKeys.length ||
            deletedSubKeysChanged ||
            retrySubKeysChanged;
        if (needsFlagWrite) {
          await _persistFallbackFlag(
            nextOwnedKeys,
            authoritative: _fallbackAuthoritative,
            deletedKeys: nextDeletedKeys,
            replacedKeys: nextReplacedKeys,
            retryWrittenSubKeys: nextRetrySubKeys,
            deletedSubKeys: nextDeletedSubKeys,
            clearedAll: _transientClearedAll,
          );
          _fallbackPersisted = true;
          _hasFallbackKeyManifest = true;
        }
      }

      _ownedFallbackKeys.add(key);
      _osOnlyReadOnlyKeys.remove(key);
      if (existingOsOnlySubKeys != null) {
        if (remainingOsOnlySubKeys.isEmpty) {
          _osOnlyReadOnlySubKeys.remove(key);
        } else {
          _osOnlyReadOnlySubKeys[key] = remainingOsOnlySubKeys;
        }
        final Map<String, dynamic>? unverifiedBucket =
            _unverifiedOsSurvivorSnapshots[key];
        if (unverifiedBucket != null && modifiedOsSubKeys.isNotEmpty) {
          modifiedOsSubKeys.forEach(unverifiedBucket.remove);
        }
      }
      _pendingFallbackCleanupKeys.remove(key);
      if (persistedPreWriteCleanup) {
        final Set<String> remainingCleanupKeys = Set<String>.from(
          _pendingFallbackCleanupKeys,
        );
        if (remainingCleanupKeys.isEmpty) {
          try {
            await _deleteFallbackEntryPersistently(pendingFallbackCleanupKey);
            _hasPendingCleanupMarker = false;
          } on Object {
            _hasPendingCleanupMarker = true;
          }
        } else {
          try {
            await _persistPendingFallbackCleanup(remainingCleanupKeys);
            _hasPendingCleanupMarker = true;
          } on Object {
            _hasPendingCleanupMarker = true;
          }
        }
      }
      _transientDeletedKeys.remove(key);
      if (recreatedAfterDeletion && remainingOsOnlySubKeys.isEmpty) {
        _transientReplacedKeys.add(key);
      }
      if (deletedSubKeysChanged || retrySubKeysChanged) {
        _transientDeletedSubKeys
          ..clear()
          ..addAll(nextDeletedSubKeys);
        _transientRetryWrittenSubKeys
          ..clear()
          ..addAll(nextRetrySubKeys);
      }
      _map[keyWithPrefix] = Map<String, dynamic>.from(value);
      return;
    }

    if (_inFlightOsMutations.isNotEmpty) {
      if (!await _awaitInFlightOsMutations(timeout: _secureStorageIoTimeout)) {
        throw TimeoutException(
          'Timed out waiting for prior OS keychain mutation to settle',
          _secureStorageIoTimeout,
        );
      }
    }

    Map<String, dynamic> valueToWrite = value;
    Map<String, Object?> confirmedAbsentForLivePrune = <String, Object?>{};
    final GenericStore<String>? keyChain = _attachedKeyChain;
    final Map<String, Object?>? pendingUncertain =
        _uncertainOsSubKeyDeletions[keyWithPrefix];
    if (pendingUncertain != null &&
        pendingUncertain.isNotEmpty &&
        keyChain != null &&
        keyChain.storageKey == key &&
        identical(value, keyChain.data)) {
      // Reconcile outside the fallback-migration try so a transient read or
      // decode error propagates cleanly instead of flipping to sticky
      // plaintext fallback, and retain uncertainty markers until the write
      // actually commits.
      final Map<String, dynamic>? settledBucket =
          await _readSettledOsBucketLocked(keyWithPrefix);
      final Map<String, Object?>? stillUncertain =
          _uncertainOsSubKeyDeletions[keyWithPrefix];
      if (stillUncertain != null && stillUncertain.isNotEmpty) {
        final Map<String, Object?> confirmedAbsent = <String, Object?>{};
        for (final MapEntry<String, Object?> entry in stillUncertain.entries) {
          if (settledBucket == null || !settledBucket.containsKey(entry.key)) {
            confirmedAbsent[entry.key] = entry.value;
          }
        }
        if (confirmedAbsent.isNotEmpty) {
          confirmedAbsentForLivePrune = confirmedAbsent;
          final Map<String, dynamic> pruned = Map<String, dynamic>.from(value);
          bool prunedAny = false;
          for (final MapEntry<String, Object?> entry
              in confirmedAbsent.entries) {
            if (pruned.containsKey(entry.key) &&
                pruned[entry.key] == entry.value) {
              pruned.remove(entry.key);
              prunedAny = true;
            }
          }
          if (prunedAny) {
            valueToWrite = pruned;
          }
        }
      }
    }

    final Set<String> mutatedDuringPersist = <String>{};
    void onKeyChainCreateDuringPersist(StoreCreateEvent<String>? args) {
      if (args != null) {
        mutatedDuringPersist.add(args.key);
      }
    }

    void onKeyChainUpdateDuringPersist(StoreUpdateEvent<String>? args) {
      if (args != null) {
        mutatedDuringPersist.add(args.key);
      }
    }

    final bool trackLiveMutationsDuringPersist =
        confirmedAbsentForLivePrune.isNotEmpty && keyChain != null;
    if (trackLiveMutationsDuringPersist) {
      keyChain.onCreate.subscribe(onKeyChainCreateDuringPersist);
      keyChain.onUpdate.subscribe(onKeyChainUpdateDuringPersist);
    }

    try {
      await _runBoundedOsMutation<void>(
        () => _secureStorage.write(
          key: keyWithPrefix,
          value: jsonEncode(valueToWrite),
        ),
      );
      final Map<String, Object?>? postWriteUncertain =
          _uncertainOsSubKeyDeletions.remove(keyWithPrefix);
      _uncertainOsKeys.remove(keyWithPrefix);
      _map[keyWithPrefix] = valueToWrite;
      if (confirmedAbsentForLivePrune.isNotEmpty &&
          postWriteUncertain != null) {
        final Map<String, Object?> stillUnmutated = <String, Object?>{
          for (final MapEntry<String, Object?> entry
              in confirmedAbsentForLivePrune.entries)
            if (postWriteUncertain.containsKey(entry.key) &&
                !mutatedDuringPersist.contains(entry.key))
              entry.key: entry.value,
        };
        if (stillUnmutated.isNotEmpty) {
          _pruneAttachedKeyChainAfterDelete(
            bucketKey: key,
            normalizedSubKeys: stillUnmutated.keys.toSet(),
            trackedKeyChain: keyChain,
            preDeleteKeyChainData: null,
            mutatedKeyChainSubKeys: mutatedDuringPersist,
            removedOsValues: stillUnmutated,
          );
        }
      }
    } on Object catch (e) {
      if (e is TimeoutException) {
        _uncertainOsKeys.add(keyWithPrefix);
      }
      final Set<String> unmutatedBeforeMigration =
          _uncertainOsSubKeyDeletions[keyWithPrefix]?.keys.toSet() ??
          const <String>{};
      await _migrateAndCommitFallbackLocked(
        error: e,
        extraEntries: <String, Map<String, dynamic>>{key: valueToWrite},
      );
      if (confirmedAbsentForLivePrune.isNotEmpty &&
          unmutatedBeforeMigration.isNotEmpty) {
        final Map<String, Object?> stillUnmutated = <String, Object?>{
          for (final MapEntry<String, Object?> entry
              in confirmedAbsentForLivePrune.entries)
            if (unmutatedBeforeMigration.contains(entry.key) &&
                !mutatedDuringPersist.contains(entry.key))
              entry.key: entry.value,
        };
        if (stillUnmutated.isNotEmpty) {
          _pruneAttachedKeyChainAfterDelete(
            bucketKey: key,
            normalizedSubKeys: stillUnmutated.keys.toSet(),
            trackedKeyChain: keyChain,
            preDeleteKeyChainData: null,
            mutatedKeyChainSubKeys: mutatedDuringPersist,
            removedOsValues: stillUnmutated,
          );
        }
      }
    } finally {
      if (trackLiveMutationsDuringPersist) {
        keyChain.onCreate.unsubscribe(onKeyChainCreateDuringPersist);
        keyChain.onUpdate.unsubscribe(onKeyChainUpdateDuringPersist);
      }
    }
  }

  @override
  Future<void> delete(String key) {
    _checkInitialized();
    return _synchronized(() => _deleteLocked(key));
  }

  Future<void> _deleteLocked(String key) async {
    if (key == fallbackFlagKey || key == pendingFallbackCleanupKey) {
      return;
    }

    final String keyWithPrefix = _addPrefix(key);

    if (_useFallbackStorage) {
      final bool ownsFallbackKey =
          !_hasFallbackKeyManifest || _ownedFallbackKeys.contains(key);
      if (!ownsFallbackKey && _fallbackAuthoritative) {
        _map.remove(keyWithPrefix);
        return;
      }

      if (ownsFallbackKey) {
        await _ensureFallbackAuthorityBeforeMutation();
        await _deleteFallbackEntryPersistently(key);
      }

      final Set<String> nextOwnedKeys = Set<String>.from(_ownedFallbackKeys)
        ..remove(key);
      final Set<String> nextDeletedKeys = Set<String>.from(
        _transientDeletedKeys,
      );
      final Set<String> nextReplacedKeys = Set<String>.from(
        _transientReplacedKeys,
      )..remove(key);
      final Map<String, Set<String>> nextRetrySubKeys = _cloneSubKeyMap(
        _transientRetryWrittenSubKeys,
      )..remove(key);
      final Map<String, Set<String>> nextDeletedSubKeys = _cloneSubKeyMap(
        _transientDeletedSubKeys,
      )..remove(key);
      if (!_fallbackAuthoritative) {
        nextDeletedKeys.add(key);
      }

      if (!_isLegacyFallbackMarker) {
        final bool needsFlagWrite =
            !_fallbackPersisted ||
            !_hasFallbackKeyManifest ||
            _ownedFallbackKeys.contains(key) ||
            _transientReplacedKeys.contains(key) ||
            _transientRetryWrittenSubKeys.containsKey(key) ||
            _transientDeletedSubKeys.containsKey(key) ||
            !_fallbackAuthoritative;
        if (needsFlagWrite) {
          await _persistFallbackFlag(
            nextOwnedKeys,
            authoritative: _fallbackAuthoritative,
            deletedKeys: nextDeletedKeys,
            replacedKeys: nextReplacedKeys,
            retryWrittenSubKeys: nextRetrySubKeys,
            deletedSubKeys: nextDeletedSubKeys,
            clearedAll: _transientClearedAll,
          );
          _fallbackPersisted = true;
          _hasFallbackKeyManifest = true;
        }
      }

      _ownedFallbackKeys.remove(key);
      _osOnlyReadOnlyKeys.remove(key);
      _osOnlyReadOnlySubKeys.remove(key);
      _unverifiedOsSurvivorSnapshots.remove(key);
      if (!_fallbackAuthoritative) {
        _transientDeletedKeys.add(key);
        _transientReplacedKeys.remove(key);
        _transientRetryWrittenSubKeys.remove(key);
        _transientDeletedSubKeys.remove(key);
      }
      _map.remove(keyWithPrefix);
      return;
    }

    try {
      if (_inFlightOsMutations.isNotEmpty) {
        if (!await _awaitInFlightOsMutations(
          timeout: _secureStorageIoTimeout,
        )) {
          throw TimeoutException(
            'Timed out waiting for prior OS keychain mutation to settle',
            _secureStorageIoTimeout,
          );
        }
      }
      await _secureStorage.delete(key: keyWithPrefix);
      _uncertainOsKeys.remove(keyWithPrefix);
      _uncertainOsSubKeyDeletions.remove(keyWithPrefix);
      _map.remove(keyWithPrefix);
    } on Object catch (e, s) {
      _logger.warning('Failed to delete key $key from secure storage', e, s);
      rethrow;
    }
  }

  @override
  Future<void> deleteAll() {
    _checkInitialized();
    return _synchronized(_deleteAllLocked);
  }

  Future<void> _deleteAllLocked() async {
    if (_useFallbackStorage) {
      await _ensureFallbackAuthorityBeforeMutation();
      final Set<String> keysToDelete =
          <String>{..._ownedFallbackKeys, ..._map.keys.map(_removePrefix)}
            ..removeAll(_osOnlyReadOnlyKeys)
            ..remove(fallbackFlagKey)
            ..remove(pendingFallbackCleanupKey);
      for (final String unprefixedKey in keysToDelete) {
        await _deleteFallbackEntryPersistently(unprefixedKey);
      }

      if (_fallbackAuthoritative) {
        await _persistFallbackFlag(const <String>{}, authoritative: true);
        _fallbackPersisted = true;
        _isLegacyFallbackMarker = false;
        _transientReplacedKeys.clear();
        _transientRetryWrittenSubKeys.clear();
        _transientDeletedSubKeys.clear();
      } else {
        await _persistFallbackFlag(
          const <String>{},
          authoritative: false,
          clearedAll: true,
        );
        _fallbackPersisted = true;
        _transientClearedAll = true;
        _transientDeletedKeys.clear();
        _transientReplacedKeys.clear();
        _transientRetryWrittenSubKeys.clear();
        _transientDeletedSubKeys.clear();
      }
      _hasFallbackKeyManifest = true;
      _ownedFallbackKeys.clear();
      _osOnlyReadOnlyKeys.clear();
      _osOnlyReadOnlySubKeys.clear();
      _unverifiedOsSurvivorSnapshots.clear();
      _map.clear();
      return;
    }

    try {
      if (_inFlightOsMutations.isNotEmpty) {
        if (!await _awaitInFlightOsMutations(
          timeout: _secureStorageIoTimeout,
        )) {
          throw TimeoutException(
            'Timed out waiting for prior OS keychain mutation to settle',
            _secureStorageIoTimeout,
          );
        }
      }
      final Map<String, String> allKeys = await _secureStorage.readAll();
      for (final String key in allKeys.keys) {
        if (key.startsWith(storagePrefix)) {
          await _secureStorage.delete(key: key);
          _map.remove(key);
        }
      }
      _uncertainOsKeys.clear();
      _uncertainOsSubKeyDeletions.clear();
      _map.clear();
    } on Object catch (e, s) {
      _logger.warning('Failed to delete all entries from secure storage', e, s);
      rethrow;
    }
  }

  bool _canLazyReadFromFallback(String key) {
    if (!_useFallbackStorage ||
        key == fallbackFlagKey ||
        key == pendingFallbackCleanupKey) {
      return false;
    }
    if (_hasFallbackKeyManifest) {
      return _ownedFallbackKeys.contains(key);
    }
    return true;
  }

  Future<({Map<String, String> rawOsEntries, Set<String> undecodableOsKeys})>
  _restoreFromSecureStorage() async {
    if (_useFallbackStorage) {
      return (
        rawOsEntries: const <String, String>{},
        undecodableOsKeys: const <String>{},
      );
    }

    final Map<String, String> allKeys = await _secureStorage.readAll().timeout(
      _startupReadTimeout,
    );
    if (_useFallbackStorage) {
      return (
        rawOsEntries: const <String, String>{},
        undecodableOsKeys: const <String>{},
      );
    }
    final Map<String, Map<String, dynamic>> restored =
        <String, Map<String, dynamic>>{};
    final Map<String, String> rawOsEntries = <String, String>{};
    final Set<String> undecodableOsKeys = <String>{};
    final String probePrefixedKey = '${storagePrefix}secure_store_probe';
    for (final MapEntry<String, String> entry in allKeys.entries) {
      if (!entry.key.startsWith(storagePrefix) ||
          entry.key == probePrefixedKey) {
        continue;
      }
      rawOsEntries[entry.key] = entry.value;
      try {
        final dynamic decodedValue = jsonDecode(entry.value);
        if (decodedValue is Map<String, dynamic>) {
          restored[entry.key] = decodedValue;
        } else {
          undecodableOsKeys.add(entry.key);
        }
      } on Object catch (e) {
        // Omit the exception object/source text so decrypted key material
        // inside malformed JSON cannot be written to application logs.
        undecodableOsKeys.add(entry.key);
        _logger.warning(
          'Failed to decode secure storage value for key '
          '${entry.key} (${e.runtimeType})',
        );
      }
    }
    _map
      ..clear()
      ..addAll(restored);
    return (rawOsEntries: rawOsEntries, undecodableOsKeys: undecodableOsKeys);
  }

  List<String> _extractStringListField(
    Map<String, dynamic> flagData,
    String fieldName,
  ) {
    final Object? rawList = flagData[fieldName];
    if (rawList is! List) {
      return const <String>[];
    }
    return rawList
        .whereType<String>()
        .where(
          (String key) =>
              key.isNotEmpty &&
              key != fallbackFlagKey &&
              key != pendingFallbackCleanupKey,
        )
        .toList();
  }

  Map<String, Set<String>> _extractSubKeyMapField(
    Map<String, dynamic> flagData,
    String fieldName,
  ) {
    final Object? rawMap = flagData[fieldName];
    if (rawMap is! Map) {
      return <String, Set<String>>{};
    }
    final Map<String, Set<String>> result = <String, Set<String>>{};
    for (final MapEntry<dynamic, dynamic> entry in rawMap.entries) {
      if (entry.key is! String || entry.value is! List) {
        continue;
      }
      final String bucketKey = entry.key as String;
      if (bucketKey.isEmpty ||
          bucketKey == fallbackFlagKey ||
          bucketKey == pendingFallbackCleanupKey) {
        continue;
      }
      final Set<String> subKeys = (entry.value as List<dynamic>)
          .whereType<String>()
          .where((String k) => k.isNotEmpty)
          .toSet();
      if (subKeys.isNotEmpty) {
        result[bucketKey] = subKeys;
      }
    }
    return result;
  }

  /// Validates a pending fallback cleanup manifest strictly (independent of
  /// legacy fallback metadata) so a malformed non-list `keys` field is never
  /// coerced to an empty list and silently discarded.
  List<String>? _parseCleanupManifestKeys(Map<String, dynamic>? manifest) {
    if (manifest == null) {
      return null;
    }
    final Object? rawKeys = manifest[_fallbackKeysField];
    if (rawKeys is! List) {
      return null;
    }
    final List<String> keys = <String>[];
    for (final Object? entry in rawKeys) {
      if (entry is! String ||
          entry.isEmpty ||
          entry == fallbackFlagKey ||
          entry == pendingFallbackCleanupKey) {
        return null;
      }
      keys.add(entry);
    }
    return keys;
  }

  Future<bool> _probeSecureStorageWritable() async {
    final String probeKey = '${storagePrefix}secure_store_probe';
    const String probeValue = 'ok';
    try {
      await _runBoundedOsMutation<void>(
        () => _secureStorage.write(key: probeKey, value: probeValue),
      );
      final String? readBack = await _secureStorage
          .read(key: probeKey)
          .timeout(_secureStorageIoTimeout);
      await _runBoundedOsMutation<void>(
        () => _secureStorage.delete(key: probeKey),
      );
      return readBack == probeValue;
    } on TimeoutException {
      return false;
    } on Object {
      try {
        await _runBoundedOsMutation<void>(
          () => _secureStorage.delete(key: probeKey),
        );
      } on Object {
        // Best-effort probe cleanup.
      }
      return false;
    }
  }

  void _enterReconciledFallbackReadView({
    required Map<String, dynamic> existingFlag,
    required Map<String, Map<String, dynamic>> reconciledMap,
    required Map<String, Map<String, dynamic>> plaintextFallbackBuckets,
    required bool hasPendingCleanup,
  }) {
    final List<String> manifestKeys = _extractStringListField(
      existingFlag,
      _fallbackKeysField,
    );
    _hasFallbackKeyManifest = true;
    _isLegacyFallbackMarker = false;
    _transientClearedAll =
        (existingFlag[_fallbackClearedAllField] as bool?) ?? false;
    _transientDeletedKeys
      ..clear()
      ..addAll(
        _extractStringListField(existingFlag, _fallbackDeletedKeysField),
      );
    _transientReplacedKeys
      ..clear()
      ..addAll(
        _extractStringListField(existingFlag, _fallbackReplacedKeysField),
      );
    _transientRetryWrittenSubKeys
      ..clear()
      ..addAll(
        _extractSubKeyMapField(existingFlag, _fallbackRetrySubKeysField),
      );
    _transientDeletedSubKeys
      ..clear()
      ..addAll(
        _extractSubKeyMapField(existingFlag, _fallbackDeletedSubKeysField),
      );
    _ownedFallbackKeys
      ..clear()
      ..addAll(manifestKeys);
    _osOnlyReadOnlyKeys
      ..clear()
      ..addAll(
        reconciledMap.keys
            .map(_removePrefix)
            .where((String k) => !_ownedFallbackKeys.contains(k)),
      );
    _osOnlyReadOnlySubKeys.clear();
    _unverifiedOsSurvivorSnapshots.clear();
    for (final MapEntry<String, Map<String, dynamic>> entry
        in reconciledMap.entries) {
      final String unprefixedKey = _removePrefix(entry.key);
      final Map<String, dynamic>? fallbackBucket =
          plaintextFallbackBuckets[unprefixedKey];
      final Map<String, String> osOnlyEntries = <String, String>{};
      for (final MapEntry<String, dynamic> subEntry in entry.value.entries) {
        final String encodedOsValue = jsonEncode(subEntry.value);
        if (fallbackBucket == null ||
            !fallbackBucket.containsKey(subEntry.key) ||
            jsonEncode(fallbackBucket[subEntry.key]) != encodedOsValue) {
          osOnlyEntries[subEntry.key] = encodedOsValue;
        }
      }
      if (osOnlyEntries.isNotEmpty) {
        _osOnlyReadOnlySubKeys[unprefixedKey] = osOnlyEntries;
      }
    }
    _map
      ..clear()
      ..addAll(reconciledMap);
    _useFallbackStorage = true;
    _fallbackPersisted = true;
    _fallbackAuthoritative = false;
    if (hasPendingCleanup) {
      _hasPendingCleanupMarker = true;
    }
  }

  Future<
    ({
      bool safeToKeepReadView,
      Map<String, Map<String, dynamic>> unverifiedSnapshots,
    })
  >
  _verifyOrRestoreOsSurvivorsLocked({
    required List<String> attemptedKeys,
    required Map<String, Map<String, dynamic>> expectedEntries,
    required Map<String, String> rawOsEntries,
  }) async {
    bool containsAllSurvivors(
      String? currentRaw,
      Map<String, dynamic> expected,
    ) {
      if (currentRaw == null) {
        return false;
      }
      try {
        final dynamic decoded = jsonDecode(currentRaw);
        if (decoded is! Map<String, dynamic>) {
          return false;
        }
        for (final MapEntry<String, dynamic> sub in expected.entries) {
          if (!decoded.containsKey(sub.key) ||
              jsonEncode(decoded[sub.key]) != jsonEncode(sub.value)) {
            return false;
          }
        }
        return true;
      } on Object {
        return false;
      }
    }

    final Map<String, Map<String, dynamic>> unverifiedSnapshots =
        <String, Map<String, dynamic>>{};
    for (final String key in attemptedKeys) {
      final Map<String, dynamic>? expected = expectedEntries[key];
      if (expected == null) {
        continue;
      }
      late final String? currentRaw;
      try {
        currentRaw = await _secureStorage
            .read(key: key)
            .timeout(_secureStorageIoTimeout);
      } on Object {
        // An unreadable or timed-out verification read (e.g. macOS Keychain
        // ACL denial/prompt timeout) proves neither intact preservation nor
        // confirmed damage: avoid copying OS-only secrets to plaintext, but
        // retain the in-memory survivor snapshot (including an empty map when
        // no keys should survive) so retry can heal OS storage if the earlier
        // write was destructive.
        unverifiedSnapshots[_removePrefix(key)] = Map<String, dynamic>.from(
          expected,
        );
        continue;
      }
      if (containsAllSurvivors(currentRaw, expected)) {
        continue;
      }
      if (expected.isEmpty) {
        if (currentRaw == null) {
          continue;
        }
        // Confirmed corruption/truncation on a bucket where no keys should
        // survive: repair directly to an empty JSON object and verify, or
        // retain an empty recovery snapshot so Retry can heal it later without
        // promoting doomed keys to authoritative fallback.
        try {
          const String emptyPayload = '{}';
          await _runBoundedOsMutation<void>(
            () => _secureStorage.write(key: key, value: emptyPayload),
          );
          final String? repairedRaw = await _secureStorage
              .read(key: key)
              .timeout(_secureStorageIoTimeout);
          if (repairedRaw == emptyPayload) {
            continue;
          }
        } on Object {
          // Keep empty snapshot below so Retry can repair once OS recovers.
        }
        unverifiedSnapshots[_removePrefix(key)] = <String, dynamic>{};
        continue;
      }
      // Verification read succeeded and proved survivors are missing or
      // corrupted (e.g. Windows std::ios::trunc wiped the entry): attempt a
      // verified restore of the original OS bucket before deciding whether
      // survivors remain recoverable in OS.
      final String? originalRaw = rawOsEntries[key];
      if (originalRaw == null) {
        return (
          safeToKeepReadView: false,
          unverifiedSnapshots: const <String, Map<String, dynamic>>{},
        );
      }
      try {
        await _runBoundedOsMutation<void>(
          () => _secureStorage.write(key: key, value: originalRaw),
        );
        final String? restoredRaw = await _secureStorage
            .read(key: key)
            .timeout(_secureStorageIoTimeout);
        if (restoredRaw != originalRaw) {
          return (
            safeToKeepReadView: false,
            unverifiedSnapshots: const <String, Map<String, dynamic>>{},
          );
        }
      } on Object {
        return (
          safeToKeepReadView: false,
          unverifiedSnapshots: const <String, Map<String, dynamic>>{},
        );
      }
    }
    return (safeToKeepReadView: true, unverifiedSnapshots: unverifiedSnapshots);
  }

  Future<void> _reconcileTransientFallbackIntoSecureStorage({
    required Map<String, dynamic> existingFlag,
    required List<String> transientKeys,
    required List<String> deletedKeys,
    required List<String> replacedKeys,
    required bool clearedAll,
    Map<String, Set<String>> retryWrittenSubKeys =
        const <String, Set<String>>{},
    Map<String, Set<String>> deletedSubKeys = const <String, Set<String>>{},
    Map<String, String> rawOsEntries = const <String, String>{},
    Set<String> undecodableOsKeys = const <String>{},
  }) async {
    // 1. Compute the fully reconciled state in memory first so both fallback
    // read-view recovery (when cleanup metadata or write-ahead barriers fail)
    // and authoritative fallback promotion have the complete view respecting
    // OS entries, transient writes, tombstones, and resets.
    final Set<String> existingOsKeys = <String>{
      ..._map.keys,
      ...rawOsEntries.keys,
    };
    final Map<String, Map<String, dynamic>> reconciledMap =
        <String, Map<String, dynamic>>{
          for (final MapEntry<String, Map<String, dynamic>> entry
              in _map.entries)
            entry.key: Map<String, dynamic>.from(entry.value),
        };
    final Set<String> osKeysToDelete = <String>{};
    final Map<String, Map<String, dynamic>> osEntriesToWrite =
        <String, Map<String, dynamic>>{};
    final Set<String> initialReplacedKeys = replacedKeys.toSet();
    final Set<String> nextReplacedKeys = Set<String>.from(initialReplacedKeys);
    final Map<String, Set<String>> nextRetrySubKeys = _cloneSubKeyMap(
      retryWrittenSubKeys,
    );
    bool hasBlockedUndecodableTarget = false;

    if (clearedAll) {
      osKeysToDelete.addAll(existingOsKeys);
      reconciledMap.clear();
    } else {
      for (final String deletedKey in deletedKeys) {
        final String prefixedKey = _addPrefix(deletedKey);
        if (reconciledMap.containsKey(prefixedKey) ||
            undecodableOsKeys.contains(prefixedKey)) {
          osKeysToDelete.add(prefixedKey);
          reconciledMap.remove(prefixedKey);
        }
      }
      for (final MapEntry<String, Set<String>> entry
          in deletedSubKeys.entries) {
        final String bucketKey = entry.key;
        if (deletedKeys.contains(bucketKey) ||
            nextReplacedKeys.contains(bucketKey)) {
          continue;
        }
        final String prefixedKey = _addPrefix(bucketKey);
        if (undecodableOsKeys.contains(prefixedKey)) {
          _logger.warning(
            'Cannot safely prune deleted sub-keys from undecodable OS entry '
            '$bucketKey during startup reconciliation; keeping tombstone '
            'pending',
          );
          hasBlockedUndecodableTarget = true;
          continue;
        }
        final Map<String, dynamic>? existingValue = reconciledMap[prefixedKey];
        if (existingValue == null) {
          continue;
        }
        bool removedAny = false;
        for (final String subKey in entry.value) {
          if (existingValue.remove(subKey) != null) {
            removedAny = true;
          }
        }
        if (removedAny) {
          osEntriesToWrite[prefixedKey] = existingValue;
          osKeysToDelete.remove(prefixedKey);
        }
      }
    }

    bool hasNonSubKeyDeletionOsWork = clearedAll || osKeysToDelete.isNotEmpty;
    final Map<String, Map<String, dynamic>> plaintextFallbackBuckets =
        <String, Map<String, dynamic>>{};
    for (final String transientKey in transientKeys) {
      Map<String, dynamic>? transientValue;
      try {
        if (!_fallbackStorage.has(transientKey)) {
          continue;
        }
        transientValue = _fallbackStorage.get(transientKey);
      } on Object catch (e) {
        // Omit exception details that could contain raw serialized values
        // (CWE-532), and abort before any OS mutations or cleanup so the
        // marker and transient fallback copy remain recoverable on retry.
        _logger.warning(
          'Failed to read transient fallback entry $transientKey during '
          'reconciliation (${e.runtimeType})',
        );
        rethrow;
      }
      if (transientValue == null) {
        continue;
      }
      final Map<String, dynamic> filteredTransientValue = _filterDeletedSubKeys(
        transientValue,
        deletedSubKeys[transientKey],
      );
      plaintextFallbackBuckets[transientKey] = filteredTransientValue;
      final String prefixedKey = _addPrefix(transientKey);
      if (undecodableOsKeys.contains(prefixedKey) &&
          !clearedAll &&
          !deletedKeys.contains(transientKey) &&
          !nextReplacedKeys.contains(transientKey)) {
        _logger.warning(
          'Cannot safely merge fallback entry $transientKey with undecodable '
          'OS entry during startup reconciliation; keeping fallback active',
        );
        reconciledMap[prefixedKey] = Map<String, dynamic>.from(
          filteredTransientValue,
        );
        hasBlockedUndecodableTarget = true;
        continue;
      }
      final Map<String, dynamic>? existingValue = reconciledMap[prefixedKey];
      if (existingValue == null || nextReplacedKeys.contains(transientKey)) {
        final Map<String, dynamic> copy = Map<String, dynamic>.from(
          filteredTransientValue,
        );
        reconciledMap[prefixedKey] = copy;
        osEntriesToWrite[prefixedKey] = copy;
        osKeysToDelete.remove(prefixedKey);
        hasNonSubKeyDeletionOsWork = true;
        if (!existingOsKeys.contains(prefixedKey)) {
          nextReplacedKeys.add(transientKey);
        }
      } else {
        final Map<String, dynamic> merged = Map<String, dynamic>.from(
          existingValue,
        );
        final Set<String> priorRetrySubKeys =
            nextRetrySubKeys[transientKey] ?? <String>{};
        final Set<String> updatedRetrySubKeys = Set<String>.from(
          priorRetrySubKeys,
        );
        bool changedEntries = false;
        for (final MapEntry<String, dynamic> subEntry
            in filteredTransientValue.entries) {
          if (!merged.containsKey(subEntry.key)) {
            merged[subEntry.key] = subEntry.value;
            updatedRetrySubKeys.add(subEntry.key);
            changedEntries = true;
          } else if (priorRetrySubKeys.contains(subEntry.key) &&
              jsonEncode(merged[subEntry.key]) != jsonEncode(subEntry.value)) {
            merged[subEntry.key] = subEntry.value;
            changedEntries = true;
          }
        }
        for (final String staleSubKey in List<String>.from(priorRetrySubKeys)) {
          if (!filteredTransientValue.containsKey(staleSubKey) &&
              merged.containsKey(staleSubKey)) {
            merged.remove(staleSubKey);
            changedEntries = true;
          }
        }
        if (updatedRetrySubKeys.isNotEmpty) {
          nextRetrySubKeys[transientKey] = updatedRetrySubKeys;
        }
        if (changedEntries) {
          reconciledMap[prefixedKey] = merged;
          osEntriesToWrite[prefixedKey] = merged;
          osKeysToDelete.remove(prefixedKey);
          hasNonSubKeyDeletionOsWork = true;
        }
      }
    }
    osKeysToDelete.removeAll(osEntriesToWrite.keys);

    if (hasBlockedUndecodableTarget) {
      _enterReconciledFallbackReadView(
        existingFlag: existingFlag,
        reconciledMap: reconciledMap,
        plaintextFallbackBuckets: plaintextFallbackBuckets,
        hasPendingCleanup: _fallbackStorage.has(pendingFallbackCleanupKey),
      );
      return;
    }

    // 1b. Read & strictly validate any existing pending cleanup manifest BEFORE
    // mutating OS storage. If unreadable or malformed, keep the full reconciled
    // read view available to Crypto (without adding OS-only entries to
    // _ownedFallbackKeys) while keeping the warning banner and Retry OS
    // Keychain action reachable and preserving the manifest untouched.
    final Set<String> existingCleanupKeys = <String>{};
    if (_fallbackStorage.has(pendingFallbackCleanupKey)) {
      bool cleanupManifestReadable = false;
      try {
        final List<String>? parsedExisting = _parseCleanupManifestKeys(
          _fallbackStorage.get(pendingFallbackCleanupKey),
        );
        if (parsedExisting != null) {
          existingCleanupKeys.addAll(parsedExisting);
          cleanupManifestReadable = true;
        } else {
          _logger.warning(
            'Pending fallback cleanup manifest is malformed during startup '
            'reconciliation; keeping fallback warning active',
          );
        }
      } on Object catch (e) {
        _logger.warning(
          'Failed to read existing pending cleanup manifest during startup '
          'reconciliation (${e.runtimeType}); keeping fallback warning active',
        );
      }
      if (!cleanupManifestReadable) {
        _enterReconciledFallbackReadView(
          existingFlag: existingFlag,
          reconciledMap: reconciledMap,
          plaintextFallbackBuckets: plaintextFallbackBuckets,
          hasPendingCleanup: true,
        );
        return;
      }
    }

    // Persist write-ahead startup merge ownership into fallbackFlagKey BEFORE
    // mutating OS storage so if startup exits or fails cleanup before retiring
    // fallbackFlagKey, a later fallback write to startup-added subkeys still
    // wins over the provisional OS write without overwriting pre-existing OS
    // keys.
    final bool intentChanged =
        nextReplacedKeys.length != initialReplacedKeys.length ||
        !nextReplacedKeys.containsAll(initialReplacedKeys) ||
        !_subKeyMapsEqual(nextRetrySubKeys, retryWrittenSubKeys);
    if (intentChanged && osEntriesToWrite.isNotEmpty) {
      try {
        await _persistFallbackFlag(
          transientKeys.toSet(),
          authoritative: false,
          deletedKeys: deletedKeys.toSet(),
          replacedKeys: nextReplacedKeys,
          retryWrittenSubKeys: nextRetrySubKeys,
          deletedSubKeys: deletedSubKeys,
          clearedAll: clearedAll,
        );
      } on Object catch (e) {
        // Keep the write-ahead barrier: never write real keychain buckets
        // without recording merge ownership. If OS writes are also failing,
        // fail closed (boot_failed per Bend wc_crash_safety); otherwise finish
        // startup in the reconciled read view so Retry OS Keychain stays
        // reachable without losing existing OS entries.
        if (!await _probeSecureStorageWritable()) {
          rethrow;
        }
        _logger.warning(
          'Failed to persist startup write-ahead merge intent before OS '
          'keychain reconciliation (${e.runtimeType}); keeping retry available',
        );
        _enterReconciledFallbackReadView(
          existingFlag: existingFlag,
          reconciledMap: reconciledMap,
          plaintextFallbackBuckets: plaintextFallbackBuckets,
          hasPendingCleanup: false,
        );
        return;
      }
    }

    // 2. Write & read-back verify reconciled entries FIRST, then apply &
    // verify OS deletes (matching explicit retry verification so silent
    // backend write/close drops on Windows never retire fallback copies).
    final List<String> attemptedOsWriteKeys = <String>[];
    final Set<String> verifiedOsWriteKeys = <String>{};
    try {
      for (final MapEntry<String, Map<String, dynamic>> entry
          in osEntriesToWrite.entries) {
        attemptedOsWriteKeys.add(entry.key);
        final String encoded = jsonEncode(entry.value);
        await _runBoundedOsMutation<void>(
          () => _secureStorage.write(key: entry.key, value: encoded),
        );
        final String? verified = await _secureStorage
            .read(key: entry.key)
            .timeout(_secureStorageIoTimeout);
        if (verified != encoded) {
          throw StateError(
            'OS secure storage write verification failed for ${entry.key}',
          );
        }
        verifiedOsWriteKeys.add(entry.key);
      }
      for (final String prefixedKey in osKeysToDelete) {
        await _runBoundedOsMutation<void>(
          () => _secureStorage.delete(key: prefixedKey),
        );
        if (await _secureStorage
                .read(key: prefixedKey)
                .timeout(_secureStorageIoTimeout) !=
            null) {
          throw StateError(
            'OS secure storage delete verification failed for $prefixedKey',
          );
        }
      }
    } on TimeoutException catch (e) {
      // Do not copy OS-held keys into plaintext authoritative fallback merely
      // because an interactive Keychain prompt wasn't answered within the init
      // timeout: keep the reconciled read view in memory in non-authoritative
      // fallback, and suppress immediate post-init background recovery so a
      // just-settled prompt does not immediately trigger another prompt (while
      // keeping explicit retrySecureStorage available).
      _skipAutomaticPostInitRecovery = true;
      _logger.warning(
        'Startup OS keychain reconciliation timed out (${e.runtimeType}); '
        'keeping non-authoritative reconciled read view',
      );
      Map<String, dynamic> activeFlag = existingFlag;
      try {
        if (_fallbackStorage.has(fallbackFlagKey)) {
          final Map<String, dynamic>? latest = _fallbackStorage.get(
            fallbackFlagKey,
          );
          if (latest != null) {
            activeFlag = latest;
          }
        }
      } on Object {
        // Fall back to the pre-reconcile flag snapshot if re-reading fails.
      }
      _enterReconciledFallbackReadView(
        existingFlag: activeFlag,
        reconciledMap: reconciledMap,
        plaintextFallbackBuckets: plaintextFallbackBuckets,
        hasPendingCleanup:
            existingCleanupKeys.isNotEmpty || _hasPendingCleanupMarker,
      );
      for (final String attemptedKey in attemptedOsWriteKeys) {
        if (verifiedOsWriteKeys.contains(attemptedKey)) {
          continue;
        }
        final Map<String, dynamic>? expected = osEntriesToWrite[attemptedKey];
        if (expected != null) {
          _unverifiedOsSurvivorSnapshots[_removePrefix(attemptedKey)] =
              Map<String, dynamic>.from(expected);
        }
      }
      return;
    } on Object catch (writeError) {
      if (MacOsKeychainFallbackSecureStorage.isUserCanceledError(writeError) ||
          writeError is PendingOsPurgeBlockedException ||
          (fallbackIsEncrypted &&
              MacOsKeychainFallbackSecureStorage.isMissingEntitlementError(
                writeError,
              ))) {
        _skipAutomaticPostInitRecovery = true;
      }
      final bool isSubKeyDeletionOnlyWork =
          deletedSubKeys.isNotEmpty && !hasNonSubKeyDeletionOsWork;
      if (isSubKeyDeletionOnlyWork) {
        // Only keep the reconciled read view when OS storage still durably
        // preserves every surviving key (or restores the original OS bucket
        // cleanly). If a destructive backend failure (e.g. Windows
        // std::ios::trunc) wiped or corrupted the OS bucket and restore failed,
        // fall through to authoritative fallback so survivors remain
        // recoverable across retry and restart.
        final ({
          bool safeToKeepReadView,
          Map<String, Map<String, dynamic>> unverifiedSnapshots,
        })
        survivorVerification = await _verifyOrRestoreOsSurvivorsLocked(
          attemptedKeys: attemptedOsWriteKeys,
          expectedEntries: osEntriesToWrite,
          rawOsEntries: rawOsEntries,
        );
        if (survivorVerification.safeToKeepReadView) {
          _logger.warning(
            'Startup OS keychain sub-key deletion failed '
            '(${writeError.runtimeType}); keeping non-authoritative reconciled '
            'read view with erasure pending',
          );
          _enterReconciledFallbackReadView(
            existingFlag: existingFlag,
            reconciledMap: reconciledMap,
            plaintextFallbackBuckets: plaintextFallbackBuckets,
            hasPendingCleanup:
                existingCleanupKeys.isNotEmpty || _hasPendingCleanupMarker,
          );
          _unverifiedOsSurvivorSnapshots
            ..clear()
            ..addAll(survivorVerification.unverifiedSnapshots);
          return;
        }
      }
      // OS keychain reads worked, but writes/deletes or read-back verification
      // failed: commit the complete reconciled state into authoritative
      // fallback storage before removing any stale transient copies.
      await _migrateAndCommitFallbackLocked(
        error: writeError,
        replacementMap: reconciledMap,
        preserveKeysOnFailure: transientKeys.toSet(),
      );
      final Set<String> reconciledUnprefixedKeys = reconciledMap.keys
          .map(_removePrefix)
          .toSet();
      for (final String staleKey in transientKeys) {
        if (!reconciledUnprefixedKeys.contains(staleKey) &&
            staleKey != fallbackFlagKey &&
            staleKey != pendingFallbackCleanupKey) {
          try {
            await _deleteFallbackEntryPersistently(staleKey);
          } on Object {
            // Best-effort cleanup of stale transient entries after the
            // authoritative marker has already been committed.
          }
        }
      }
      return;
    }

    // 3. OS reconciliation & verification succeeded: persist explicit cleanup
    // ownership BEFORE retiring fallbackFlagKey so a crash or failed Linux
    // SharedPreferences disk deletion keeps the warning active and retries
    // cleanup on subsequent attempts.
    final Set<String> keysToClean =
        <String>{
            ...transientKeys,
            ..._pendingFallbackCleanupKeys,
            ...existingCleanupKeys,
          }
          ..remove(fallbackFlagKey)
          ..remove(pendingFallbackCleanupKey);

    bool persistedCleanupMarker = false;
    if (keysToClean.isNotEmpty) {
      await _persistPendingFallbackCleanup(keysToClean);
      persistedCleanupMarker = true;
    }

    try {
      await _deleteFallbackEntryPersistently(fallbackFlagKey);
      _pendingFlagRetirement = false;
    } on Object catch (e, s) {
      _pendingFlagRetirement = true;
      _logger.warning(
        'Failed to retire transient secure storage fallback marker',
        e,
        s,
      );
      if (persistedCleanupMarker) {
        _hasPendingCleanupMarker = true;
        _pendingFallbackCleanupKeys
          ..clear()
          ..addAll(keysToClean);
      }
      rethrow;
    }

    _map
      ..clear()
      ..addAll(reconciledMap);
    _transientClearedAll = false;
    _transientDeletedKeys.clear();
    _transientReplacedKeys.clear();
    _transientRetryWrittenSubKeys.clear();
    _transientDeletedSubKeys.clear();

    final Set<String> failedCleanupKeys = <String>{};
    for (final String unprefixedKey in keysToClean) {
      try {
        await _deleteFallbackEntryPersistently(unprefixedKey);
      } on Object catch (e, s) {
        _logger.warning(
          'Failed to clean up transient fallback entry $unprefixedKey',
          e,
          s,
        );
        failedCleanupKeys.add(unprefixedKey);
      }
    }

    _pendingFallbackCleanupKeys
      ..clear()
      ..addAll(failedCleanupKeys);

    if (failedCleanupKeys.isNotEmpty) {
      try {
        await _persistPendingFallbackCleanup(failedCleanupKeys);
        _hasPendingCleanupMarker = true;
      } on Object catch (e, s) {
        _hasPendingCleanupMarker = persistedCleanupMarker;
        _logger.warning(
          'Failed to update pending fallback cleanup manifest after startup '
          'reconciliation',
          e,
          s,
        );
      }
      return;
    }

    if (persistedCleanupMarker ||
        _hasPendingCleanupMarker ||
        _fallbackStorage.has(pendingFallbackCleanupKey)) {
      try {
        await _deleteFallbackEntryPersistently(pendingFallbackCleanupKey);
        _hasPendingCleanupMarker = false;
      } on Object catch (e, s) {
        _hasPendingCleanupMarker = true;
        _logger.warning(
          'Deleted transient fallback copies on startup but failed clearing '
          'pending cleanup marker',
          e,
          s,
        );
      }
    }
  }

  Future<void> _clearTransientFallbackData(
    List<String> transientKeys, {
    bool rethrowOnMarkerDeleteFailure = true,
  }) async {
    try {
      await _deleteFallbackEntryPersistently(fallbackFlagKey);
      _pendingFlagRetirement = false;
    } on Object catch (e, s) {
      _logger.warning(
        'Failed to retire transient secure storage fallback marker',
        e,
        s,
      );
      if (rethrowOnMarkerDeleteFailure) {
        _pendingFlagRetirement = true;
        rethrow;
      }
      return;
    }

    for (final String key in transientKeys) {
      try {
        await _deleteFallbackEntryPersistently(key);
      } on Object catch (e, s) {
        _logger.warning(
          'Failed to clean up transient fallback entry $key',
          e,
          s,
        );
      }
    }
  }

  Future<void> _restoreFromFallback({Map<String, dynamic>? flagData}) async {
    try {
      final Map<String, dynamic>? resolvedFlag =
          flagData ??
          (_fallbackStorage.has(fallbackFlagKey)
              ? _fallbackStorage.get(fallbackFlagKey)
              : null);
      final Object? rawKeys = resolvedFlag?[_fallbackKeysField];
      if (rawKeys is! List) {
        // Legacy fallback flag without an explicit key manifest: keep lazy
        // lookup enabled until deleteAll() resets the store so unread legacy
        // entries are never hidden.
        _hasFallbackKeyManifest = false;
        _isLegacyFallbackMarker = true;
        return;
      }

      _hasFallbackKeyManifest = true;
      _isLegacyFallbackMarker = false;
      _transientClearedAll =
          (resolvedFlag![_fallbackClearedAllField] as bool?) ?? false;
      _transientDeletedKeys
        ..clear()
        ..addAll(
          _extractStringListField(resolvedFlag, _fallbackDeletedKeysField),
        );
      _transientReplacedKeys
        ..clear()
        ..addAll(
          _extractStringListField(resolvedFlag, _fallbackReplacedKeysField),
        );
      _transientRetryWrittenSubKeys
        ..clear()
        ..addAll(
          _extractSubKeyMapField(resolvedFlag, _fallbackRetrySubKeysField),
        );
      _transientDeletedSubKeys
        ..clear()
        ..addAll(
          _extractSubKeyMapField(resolvedFlag, _fallbackDeletedSubKeysField),
        );

      // Register the entire manifest in _ownedFallbackKeys before reading any
      // value so a per-entry read error cannot drop later keys from ownership.
      final List<String> manifestKeys = _extractStringListField(
        resolvedFlag,
        _fallbackKeysField,
      );
      _ownedFallbackKeys
        ..clear()
        ..addAll(manifestKeys);

      for (final String key in manifestKeys) {
        try {
          if (_fallbackStorage.has(key)) {
            final Map<String, dynamic>? value = _fallbackStorage.get(key);
            if (value != null) {
              _map[_addPrefix(key)] = _filterDeletedSubKeys(
                value,
                _transientDeletedSubKeys[key],
              );
            }
          }
        } on Object catch (e) {
          // Omit exception details that could contain raw serialized values
          // (CWE-532), while keeping the key in _ownedFallbackKeys so later
          // writes do not evict it.
          _logger.warning(
            'Failed to restore fallback storage entry for key $key '
            '(${e.runtimeType})',
          );
        }
      }
    } on Object catch (e) {
      _logger.warning('Failed to restore from fallback storage', e);
    }
  }

  /// Copies all current entries (with any pending mutation applied) to
  /// [_fallbackStorage] before persisting [fallbackFlagKey]. If copying any
  /// entry or persisting the marker fails, the exception propagates and the
  /// store remains on secure storage so a subsequent call or relaunch can
  /// retry migration without data loss.
  Future<void> _migrateAndCommitFallbackLocked({
    required Object error,
    Map<String, Map<String, dynamic>> extraEntries =
        const <String, Map<String, dynamic>>{},
    Map<String, Map<String, dynamic>>? replacementMap,
    Set<String> preserveKeysOnFailure = const <String>{},
  }) async {
    _logger.warning(
      'Secure storage failed, switching WalletConnect secure store to '
      'fallback storage (${_fallbackStorage.runtimeType})',
      error,
    );

    final Map<String, Map<String, dynamic>> sourceMap = replacementMap ?? _map;
    final Map<String, Map<String, dynamic>> targetEntries =
        <String, Map<String, dynamic>>{
          for (final MapEntry<String, Map<String, dynamic>> entry
              in sourceMap.entries)
            _removePrefix(entry.key): entry.value,
          ...extraEntries,
        };

    final Set<String> existingCleanupKeys = <String>{};
    if (_fallbackStorage.has(pendingFallbackCleanupKey)) {
      final List<String>? parsedExisting = _parseCleanupManifestKeys(
        _fallbackStorage.get(pendingFallbackCleanupKey),
      );
      if (parsedExisting == null) {
        throw StateError(
          'Pending fallback cleanup manifest is malformed before fallback '
          'migration',
        );
      }
      existingCleanupKeys.addAll(parsedExisting);
    }

    Map<String, dynamic>? previousFlag;
    if (_fallbackStorage.has(fallbackFlagKey)) {
      final Map<String, dynamic>? rawPrev = _fallbackStorage.get(
        fallbackFlagKey,
      );
      if (rawPrev != null) {
        previousFlag = Map<String, dynamic>.from(rawPrev);
      }
    }

    final Set<String> targetKeys = Set<String>.from(targetEntries.keys)
      ..remove(fallbackFlagKey)
      ..remove(pendingFallbackCleanupKey);
    final Set<String> preWriteCleanupKeys = <String>{
      ...existingCleanupKeys,
      ..._pendingFallbackCleanupKeys,
      ...targetKeys,
    };

    // Persist explicit cleanup tracking BEFORE copying any transport key into
    // SharedPreferences so a failed disk write on Linux cannot publish an
    // untracked plaintext copy into the shared plugin cache or onto disk.
    bool persistedCleanupMarker = false;
    if (preWriteCleanupKeys.isNotEmpty) {
      await _persistPendingFallbackCleanup(preWriteCleanupKeys);
      persistedCleanupMarker = true;
    }

    final Set<String> attemptedKeys = <String>{};
    bool attemptedFlagWrite = false;
    try {
      for (final MapEntry<String, Map<String, dynamic>> entry
          in targetEntries.entries) {
        if (entry.key == fallbackFlagKey ||
            entry.key == pendingFallbackCleanupKey) {
          continue;
        }
        attemptedKeys.add(entry.key);
        await _setFallbackEntryPersistently(entry.key, entry.value);
      }

      final Set<String> nextOwnedKeys = replacementMap != null
          ? Set<String>.from(targetKeys)
          : <String>{..._ownedFallbackKeys, ...targetKeys};

      attemptedFlagWrite = true;
      await _persistFallbackFlag(nextOwnedKeys, authoritative: true);

      if (replacementMap != null) {
        _map
          ..clear()
          ..addAll(replacementMap);
      }
      _useFallbackStorage = true;
      _fallbackPersisted = true;
      _fallbackAuthorityUncertain = false;
      _pendingFlagRetirement = false;
      _fallbackAuthoritative = true;
      _hasFallbackKeyManifest = true;
      _isLegacyFallbackMarker = false;
      _transientClearedAll = false;
      _transientDeletedKeys.clear();
      _transientReplacedKeys.clear();
      _transientRetryWrittenSubKeys.clear();
      _transientDeletedSubKeys.clear();
      _osOnlyReadOnlyKeys.clear();
      _osOnlyReadOnlySubKeys.clear();
      _unverifiedOsSurvivorSnapshots.clear();
      _uncertainOsKeys.clear();
      _uncertainOsSubKeyDeletions.clear();
      _ownedFallbackKeys
        ..clear()
        ..addAll(nextOwnedKeys);

      final Set<String> remainingCleanupKeys = <String>{
        ...existingCleanupKeys,
        ..._pendingFallbackCleanupKeys,
      }..removeAll(nextOwnedKeys);
      _pendingFallbackCleanupKeys
        ..clear()
        ..addAll(remainingCleanupKeys);

      if (remainingCleanupKeys.isEmpty) {
        if (persistedCleanupMarker ||
            _hasPendingCleanupMarker ||
            _fallbackStorage.has(pendingFallbackCleanupKey)) {
          try {
            await _deleteFallbackEntryPersistently(pendingFallbackCleanupKey);
            _hasPendingCleanupMarker = false;
          } on Object {
            _hasPendingCleanupMarker = true;
          }
        }
      } else {
        try {
          await _persistPendingFallbackCleanup(remainingCleanupKeys);
          _hasPendingCleanupMarker = true;
        } on Object {
          _hasPendingCleanupMarker = true;
        }
      }

      for (final MapEntry<String, Map<String, dynamic>> entry
          in extraEntries.entries) {
        _map[_addPrefix(entry.key)] = entry.value;
      }
      _syncFallbackNotifier();
    } on Object {
      // If writing the authoritative fallbackFlagKey failed on Linux, the
      // tentative marker may already be in the plugin cache. Restore the
      // previous marker (or remove the tentative marker if none existed) BEFORE
      // deleting any staged copies so a subsequent delete cannot flush an
      // authoritative marker pointing at deleted copies.
      bool markerAuthorityResolved = true;
      if (attemptedFlagWrite) {
        try {
          if (previousFlag != null) {
            await _setFallbackEntryPersistently(fallbackFlagKey, previousFlag);
          } else {
            await _deleteFallbackEntryPersistently(fallbackFlagKey);
          }
        } on Object {
          markerAuthorityResolved = false;
        }
      }

      if (!markerAuthorityResolved) {
        _fallbackAuthorityUncertain = true;
        final Set<String> preservedPending = <String>{
          ...existingCleanupKeys,
          ..._pendingFallbackCleanupKeys,
          for (final String key in attemptedKeys)
            if (!preserveKeysOnFailure.contains(key)) key,
        };
        _pendingFallbackCleanupKeys
          ..clear()
          ..addAll(preservedPending);
        if (persistedCleanupMarker || preservedPending.isNotEmpty) {
          _hasPendingCleanupMarker = true;
        }
        _syncFallbackNotifier();
        rethrow;
      }

      // Marker authority is confirmed: try checked removal of any newly
      // attempted copies and keep any that fail tracked in pending cleanup so
      // isUsingFallback stays true and retrySecureStorage cannot report clean
      // secure mode while a plaintext copy remains cached or on disk.
      final Set<String> failedCleanupKeys = <String>{};
      for (final String key in attemptedKeys) {
        if (preserveKeysOnFailure.contains(key)) {
          continue;
        }
        try {
          await _deleteFallbackEntryPersistently(key);
        } on Object {
          failedCleanupKeys.add(key);
        }
      }
      final Set<String> remainingPending = <String>{
        ...existingCleanupKeys,
        ..._pendingFallbackCleanupKeys,
        ...failedCleanupKeys,
      };
      _pendingFallbackCleanupKeys
        ..clear()
        ..addAll(remainingPending);

      if (remainingPending.isNotEmpty) {
        _hasPendingCleanupMarker = true;
        try {
          await _persistPendingFallbackCleanup(remainingPending);
        } on Object {
          // Keep in-memory pending cleanup set and existing manifest intact.
        }
      } else if (persistedCleanupMarker) {
        try {
          await _deleteFallbackEntryPersistently(pendingFallbackCleanupKey);
          _hasPendingCleanupMarker = false;
        } on Object {
          _hasPendingCleanupMarker = true;
        }
      }
      _syncFallbackNotifier();
      rethrow;
    }
  }

  Future<void> _persistFallbackFlag(
    Set<String> ownedKeys, {
    required bool authoritative,
    Set<String> deletedKeys = const <String>{},
    Set<String> replacedKeys = const <String>{},
    Map<String, Set<String>> retryWrittenSubKeys =
        const <String, Set<String>>{},
    Map<String, Set<String>> deletedSubKeys = const <String, Set<String>>{},
    bool clearedAll = false,
  }) async {
    final List<String> sortedKeys = ownedKeys.toList()..sort();
    final Map<String, List<String>> encodedRetrySubKeys =
        <String, List<String>>{
          for (final MapEntry<String, Set<String>> entry
              in retryWrittenSubKeys.entries)
            if (entry.value.isNotEmpty)
              entry.key: (entry.value.toList()..sort()),
        };
    final Map<String, List<String>>
    encodedDeletedSubKeys = <String, List<String>>{
      for (final MapEntry<String, Set<String>> entry in deletedSubKeys.entries)
        if (entry.value.isNotEmpty) entry.key: (entry.value.toList()..sort()),
    };
    final Map<String, dynamic> payload = <String, dynamic>{
      'enabled': true,
      _fallbackAuthoritativeField: authoritative,
      _fallbackKeysField: sortedKeys,
      if (!authoritative && deletedKeys.isNotEmpty)
        _fallbackDeletedKeysField: (deletedKeys.toList()..sort()),
      if (!authoritative && replacedKeys.isNotEmpty)
        _fallbackReplacedKeysField: (replacedKeys.toList()..sort()),
      if (!authoritative && encodedRetrySubKeys.isNotEmpty)
        _fallbackRetrySubKeysField: encodedRetrySubKeys,
      if (!authoritative && encodedDeletedSubKeys.isNotEmpty)
        _fallbackDeletedSubKeysField: encodedDeletedSubKeys,
      if (!authoritative && clearedAll) _fallbackClearedAllField: true,
    };
    try {
      await _setFallbackEntryPersistently(fallbackFlagKey, payload);
    } on Object catch (e, s) {
      _logger.warning('Failed to persist secure storage fallback marker', e, s);
      rethrow;
    }
  }

  String _addPrefix(String key) => '$storagePrefix$key';

  String _removePrefix(String key) =>
      key.startsWith(storagePrefix) ? key.substring(storagePrefix.length) : key;

  void _checkInitialized() {
    if (!_initialized) {
      // ReownCoreError does not implement Error/Exception upstream.
      // ignore: only_throw_errors
      throw Errors.getInternalError(Errors.NOT_INITIALIZED);
    }
  }
}
