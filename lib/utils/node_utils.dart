import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:equatable/equatable.dart';
import 'package:flutter/foundation.dart'
    show ValueListenable, ValueNotifier, visibleForTesting;
import 'package:hive_ce/hive_ce.dart';
import 'package:logging/logging.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:zenon_syrius_wallet_flutter/embedded_node/embedded_node.dart';
import 'package:zenon_syrius_wallet_flutter/embedded_node/embedded_node_storage.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/model/model.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/coalescing_rpc_client.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/input_validators.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notification_utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/release_update_service.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

int _kHeight = 0;

/// Immutable snapshot of active node and chain identifiers published by
/// [NodeUtils.connectionStateListenable].
final class NodeConnectionSnapshot extends Equatable {
  /// Creates a [NodeConnectionSnapshot].
  const NodeConnectionSnapshot({
    required this.currentNode,
    required this.connectedNodeChainId,
    required this.clientChainId,
    required this.revision,
  });

  /// Currently selected node identifier or WebSocket URL.
  final String? currentNode;

  /// Chain identifier reported by the currently connected node, if known.
  final int? connectedNodeChainId;

  /// Configured client chain identifier used for transaction signing.
  final int clientChainId;

  /// Monotonically incremented revision whenever node or chain state changes.
  final int revision;

  @override
  List<Object?> get props => <Object?>[
    currentNode,
    connectedNodeChainId,
    clientChainId,
    revision,
  ];
}

/// Result of probing a candidate node's chain identifier over an independent
/// short-lived WebSocket connection without mutating the live [zenon] client.
final class NodeChainProbeResult extends Equatable {
  /// Independent probe succeeded and returned [chainId].
  const NodeChainProbeResult.probed(int this.chainId, {this.latencyMs})
    : reachable = true,
      supported = true,
      portOccupied = false;

  /// Independent probe could not reach the candidate endpoint.
  const NodeChainProbeResult.unreachable()
    : chainId = null,
      reachable = false,
      supported = true,
      portOccupied = false,
      latencyMs = null;

  /// Target TCP port is already occupied by a listener that rejected the
  /// WebSocket upgrade or does not speak Zenon WebSocket RPC (for example, a
  /// foreign HTTP or raw TCP service).
  const NodeChainProbeResult.portOccupied({this.latencyMs})
    : chainId = null,
      reachable = false,
      supported = true,
      portOccupied = true;

  /// Independent probing is not applicable for this candidate (for example,
  /// a stopped embedded node or a mock repository); fall back to connecting
  /// directly.
  const NodeChainProbeResult.unsupported()
    : chainId = null,
      reachable = false,
      supported = false,
      portOccupied = false,
      latencyMs = null;

  /// Probed frontier momentum chain identifier, if [supported] and [reachable].
  final int? chainId;

  /// Whether the independent probe reached a Zenon WebSocket endpoint.
  final bool reachable;

  /// Whether independent probing was supported for this candidate.
  final bool supported;

  /// Whether a foreign TCP/HTTP listener is already occupying the target port.
  final bool portOccupied;

  /// Optional round-trip probe latency in milliseconds.
  final int? latencyMs;

  @override
  List<Object?> get props => <Object?>[
    chainId,
    reachable,
    supported,
    portOccupied,
    latencyMs,
  ];
}

final class _StandaloneLocalhostChainConsent {
  const _StandaloneLocalhostChainConsent({
    required this.endpoint,
    required this.nodeChainId,
    required this.clientChainId,
  });

  final String endpoint;
  final int nodeChainId;
  final int clientChainId;
}

/// Utilities for managing embedded and remote Zenon node connections.
class NodeUtils {
  static const Duration _defaultWsRetryDelay = Duration(seconds: 5);
  static const List<Duration> _embeddedWsRetryBackoff = <Duration>[
    Duration(milliseconds: 200),
    Duration(milliseconds: 500),
    Duration(seconds: 1),
    Duration(seconds: 2),
    Duration(seconds: 5),
  ];
  static const int _unreceivedFetchConcurrency = 6;
  static const Duration _defaultEmbeddedStopTimeout = Duration(seconds: 30);

  static bool _wsConnectedCallbackRegistered = false;
  static Object? _wsCallbackClientIdentity;
  static int _wsSessionGeneration = 0;
  static StreamSubscription<Map<String, dynamic>?>?
  _unreceivedBlocksSubscription;
  static Stream<Map<String, dynamic>?>? _lastResponseBroadcaster;
  static Timer? _nodeSyncingNotificationTimer;
  static Timer? _wsRetryTimer;
  static int _wsRetryAttempt = 0;
  static bool _reconnectInFlight = false;
  static bool _retryLoopActive = false;
  static bool _lastProbeLeftStaleConnecting = false;
  static Future<void> _wsDialQueue = Future<void>.value();
  static bool _wsDialInFlight = false;
  static Completer<void>? _embeddedNodeStopCompleter;
  static StreamSubscription<dynamic>? _embeddedNodeStopSubscription;
  static Future<void>? _embeddedNodeStopCancelFuture;
  static bool _embeddedNodeStopActiveWait = false;
  static Future<void> Function()? _pendingOnboardingFailover;
  static String? _pendingOnboardingFailoverNode;
  static int _connectionSnapshotRevision = 0;

  /// Optional override for the localhost safety probe performed by
  /// [initWebSocketClient] and background reconnect attempts in unit tests.
  @visibleForTesting
  static Future<NodeChainProbeResult> Function(String url)?
  debugLocalhostProbeForTesting;

  static _StandaloneLocalhostChainConsent? _acceptedStandaloneLocalhostConsent;
  static bool _standaloneLocalhostConsentClearedInSession = false;

  /// Standalone localhost chain ID that the user explicitly accepted despite
  /// mismatching the configured client chain ID, or `null` if none is cached
  /// in memory.
  static int? get acceptedStandaloneLocalhostChainId =>
      _acceptedStandaloneLocalhostConsent?.nodeChainId;

  static _StandaloneLocalhostChainConsent? _readPersistedStandaloneConsent({
    SharedPrefsService? prefs,
  }) {
    final SharedPrefsService? resolvedPrefs = prefs ?? sharedPrefsService;
    if (resolvedPrefs == null) {
      return null;
    }
    final Object? raw = resolvedPrefs.get(
      kAcceptedStandaloneLocalhostChainConsentKey,
    );
    if (raw == null) {
      return null;
    }
    Object? decoded = raw;
    if (raw is String) {
      if (raw.trim().isEmpty) {
        return null;
      }
      try {
        decoded = json.decode(raw);
      } on Object {
        return null;
      }
    }
    if (decoded is! Map<dynamic, dynamic>) {
      return null;
    }
    final Object? endpoint = decoded['endpoint'];
    final Object? nodeChainId = decoded['nodeChainId'];
    final Object? clientChainId = decoded['clientChainId'];
    if (endpoint is! String ||
        endpoint != kLocalhostDefaultNodeUrl ||
        nodeChainId is! int ||
        nodeChainId <= 0 ||
        clientChainId is! int ||
        clientChainId <= 0) {
      return null;
    }
    return _StandaloneLocalhostChainConsent(
      endpoint: endpoint,
      nodeChainId: nodeChainId,
      clientChainId: clientChainId,
    );
  }

  /// Returns `true` when the user has explicitly accepted connecting to a
  /// standalone localhost node reporting [nodeChainId] while the configured
  /// client chain ID is [clientChainId] (defaulting to the current configured
  /// client chain ID) on [endpoint] (`ws://127.0.0.1:35998`).
  static bool isStandaloneLocalhostChainAccepted(
    int nodeChainId, {
    String endpoint = kLocalhostDefaultNodeUrl,
    int? clientChainId,
    SharedPrefsService? prefs,
  }) {
    if (nodeChainId <= 0 || endpoint != kLocalhostDefaultNodeUrl) {
      return false;
    }
    final int effectiveClientChainId =
        clientChainId ?? _configuredClientChainId(prefs: prefs);
    if (effectiveClientChainId <= 0) {
      return false;
    }
    if (_standaloneLocalhostConsentClearedInSession &&
        _acceptedStandaloneLocalhostConsent == null) {
      return false;
    }
    final _StandaloneLocalhostChainConsent? consent =
        _acceptedStandaloneLocalhostConsent ??
        _readPersistedStandaloneConsent(prefs: prefs);
    if (consent == null) {
      return false;
    }
    return consent.endpoint == kLocalhostDefaultNodeUrl &&
        consent.nodeChainId == nodeChainId &&
        consent.clientChainId == effectiveClientChainId;
  }

  /// Records and persists explicit user consent to connect to a standalone
  /// localhost node on [nodeChainId] while the client chain ID is
  /// [clientChainId], scoped strictly to
  /// `(endpoint, nodeChainId, clientChainId)`.
  static Future<void> setAcceptedStandaloneLocalhostChainId(
    int nodeChainId, {
    String endpoint = kLocalhostDefaultNodeUrl,
    int? clientChainId,
    SharedPrefsService? prefs,
  }) async {
    if (nodeChainId <= 0 || endpoint != kLocalhostDefaultNodeUrl) {
      await clearAcceptedStandaloneLocalhostChainId(prefs: prefs);
      return;
    }
    final int effectiveClientChainId =
        clientChainId ?? _configuredClientChainId(prefs: prefs);
    if (effectiveClientChainId <= 0) {
      await clearAcceptedStandaloneLocalhostChainId(prefs: prefs);
      return;
    }
    final _StandaloneLocalhostChainConsent consent =
        _StandaloneLocalhostChainConsent(
          endpoint: kLocalhostDefaultNodeUrl,
          nodeChainId: nodeChainId,
          clientChainId: effectiveClientChainId,
        );
    _acceptedStandaloneLocalhostConsent = consent;
    _standaloneLocalhostConsentClearedInSession = false;
    final SharedPrefsService? resolvedPrefs = prefs ?? sharedPrefsService;
    if (resolvedPrefs != null) {
      await resolvedPrefs.put(
        kAcceptedStandaloneLocalhostChainConsentKey,
        json.encode(<String, Object>{
          'endpoint': consent.endpoint,
          'nodeChainId': consent.nodeChainId,
          'clientChainId': consent.clientChainId,
        }),
      );
    }
  }

  /// Clears both in-memory and persisted standalone localhost chain mismatch
  /// consent.
  static Future<void> clearAcceptedStandaloneLocalhostChainId({
    SharedPrefsService? prefs,
  }) async {
    _acceptedStandaloneLocalhostConsent = null;
    _standaloneLocalhostConsentClearedInSession = true;
    final SharedPrefsService? resolvedPrefs = prefs ?? sharedPrefsService;
    if (resolvedPrefs != null &&
        resolvedPrefs.get(kAcceptedStandaloneLocalhostChainConsentKey) !=
            null) {
      await resolvedPrefs.put(
        kAcceptedStandaloneLocalhostChainConsentKey,
        null,
      );
    }
    _standaloneLocalhostConsentClearedInSession = false;
  }

  /// Clears only the in-memory standalone localhost consent cache to simulate
  /// an app restart in unit tests while preserving [SharedPrefsService].
  @visibleForTesting
  static void clearInMemoryStandaloneLocalhostConsentForTesting() {
    _acceptedStandaloneLocalhostConsent = null;
    _standaloneLocalhostConsentClearedInSession = false;
  }

  static final ValueNotifier<NodeConnectionSnapshot> _connectionStateNotifier =
      ValueNotifier<NodeConnectionSnapshot>(
        NodeConnectionSnapshot(
          currentNode: kCurrentNode,
          connectedNodeChainId: kNodeChainId,
          clientChainId: getChainIdentifier(),
          revision: 0,
        ),
      );

  /// Delay between background WebSocket reconnect attempts.
  ///
  /// Exposed so unit tests can exercise the cancellable retry loop quickly.
  @visibleForTesting
  static Duration wsRetryDelay = _defaultWsRetryDelay;

  /// Whether a background WebSocket retry loop is currently active.
  @visibleForTesting
  static bool get isRetryLoopActiveForTesting => _retryLoopActive;

  /// Monotonically incremented generation for the active WebSocket session.
  ///
  /// Incremented whenever [resetWebSocketSession] invalidates an older
  /// connection so callers can discard stale async results.
  static int get webSocketSessionGeneration => _wsSessionGeneration;

  /// Reactive listenable updated whenever the active node, connected node chain
  /// identifier, or client chain identifier changes.
  static ValueListenable<NodeConnectionSnapshot>
  get connectionStateListenable => _connectionStateNotifier;

  /// Updates [kCurrentNode] and notifies [connectionStateListenable].
  static void setCurrentNode(String? node) {
    final bool nodeChanged = kCurrentNode != node;
    kCurrentNode = node;
    final String resolvedUrl = resolveWebSocketUrl(node);
    if (resolvedUrl.isNotEmpty && resolvedUrl != kLocalhostDefaultNodeUrl) {
      _acceptedStandaloneLocalhostConsent = null;
      unawaited(clearAcceptedStandaloneLocalhostChainId());
    }
    if (nodeChanged) {
      _invalidateNodeCaches();
    }
    notifyNodeStateChanged();
  }

  /// Updates [kNodeChainId] and notifies [connectionStateListenable].
  static void setConnectedNodeChainId(int? chainId) {
    kNodeChainId = chainId;
    notifyNodeStateChanged();
  }

  /// Atomically updates [kCurrentNode] and (when [updateChainId] is `true`)
  /// [kNodeChainId], publishing a single [connectionStateListenable] snapshot
  /// so listeners never observe a mixed `(newNode, oldChainId)` state.
  static void setCurrentNodeAndChainId(
    String? node, {
    int? connectedNodeChainId,
    bool updateChainId = true,
  }) {
    final bool nodeChanged = kCurrentNode != node;
    kCurrentNode = node;
    final String resolvedUrl = resolveWebSocketUrl(node);
    if (resolvedUrl.isNotEmpty && resolvedUrl != kLocalhostDefaultNodeUrl) {
      _acceptedStandaloneLocalhostConsent = null;
      unawaited(clearAcceptedStandaloneLocalhostChainId());
    }
    if (updateChainId) {
      kNodeChainId = connectedNodeChainId;
    }
    if (nodeChanged) {
      _invalidateNodeCaches();
    }
    notifyNodeStateChanged();
  }

  static void _invalidateNodeCaches() {
    invalidateCoalescingRpcCache(zenon);
    if (sl.isRegistered<NodeSyncMonitor>()) {
      sl<NodeSyncMonitor>().invalidate();
    }
  }

  /// Publishes the current [kCurrentNode], [kNodeChainId], and SDK client chain
  /// identifier to [connectionStateListenable].
  static void notifyNodeStateChanged() {
    final int clientChainId = getChainIdentifier();
    final NodeConnectionSnapshot current = _connectionStateNotifier.value;
    if (current.currentNode == kCurrentNode &&
        current.connectedNodeChainId == kNodeChainId &&
        current.clientChainId == clientChainId) {
      return;
    }
    _connectionSnapshotRevision += 1;
    _connectionStateNotifier.value = NodeConnectionSnapshot(
      currentNode: kCurrentNode,
      connectedNodeChainId: kNodeChainId,
      clientChainId: clientChainId,
      revision: _connectionSnapshotRevision,
    );
  }

  /// Whether mobile onboarding auto-node failover is currently probing
  /// candidate nodes.
  static bool isAutoNodeFailoverInFlight = false;

  /// Registers a pending mobile onboarding failover runner for [forNode] so
  /// wallet initialization can defer to failover instead of launching a
  /// competing single-node retry loop.
  static void registerPendingOnboardingFailover(
    Future<void> Function() connectInBackground, {
    required String forNode,
  }) {
    _pendingOnboardingFailover = connectInBackground;
    _pendingOnboardingFailoverNode = resolveWebSocketUrl(forNode);
  }

  /// Clears any registered pending mobile onboarding failover runner.
  static void clearPendingOnboardingFailover([
    Future<void> Function()? matcher,
  ]) {
    if (matcher == null || identical(_pendingOnboardingFailover, matcher)) {
      _pendingOnboardingFailover = null;
      _pendingOnboardingFailoverNode = null;
    }
  }

  /// Consumes and returns a pending mobile onboarding failover runner if one
  /// matches [forNode] (defaulting to [kCurrentNode]).
  static Future<void> Function()? consumePendingOnboardingFailover({
    String? forNode,
  }) {
    final Future<void> Function()? pending = _pendingOnboardingFailover;
    final String? expectedUrl = _pendingOnboardingFailoverNode;
    _pendingOnboardingFailover = null;
    _pendingOnboardingFailoverNode = null;
    if (pending == null) {
      return null;
    }
    final String currentUrl = resolveWebSocketUrl(forNode ?? kCurrentNode);
    if (expectedUrl != null &&
        expectedUrl.isNotEmpty &&
        currentUrl.isNotEmpty &&
        expectedUrl != currentUrl) {
      return null;
    }
    return pending;
  }

  /// Resolves [node] into the effective WebSocket URL used by [WsClient].
  static String resolveWebSocketUrl(String? node) {
    final String trimmed = node?.trim() ?? '';
    if (trimmed.isEmpty) {
      return '';
    }
    return trimmed == kEmbeddedNode ? kLocalhostDefaultNodeUrl : trimmed;
  }

  /// Returns `true` when [zenon]'s WebSocket client is currently running, open,
  /// and already connected to [node].
  static bool isWebSocketConnectedToNode(String? node) {
    final Zenon? client = zenon;
    if (client == null) {
      return false;
    }
    final String targetUrl = resolveWebSocketUrl(node);
    if (targetUrl.isEmpty) {
      return false;
    }
    try {
      if (client.wsClient.status() != WebsocketStatus.running ||
          client.wsClient.isClosed()) {
        return false;
      }
      return client.wsClient.url == targetUrl;
    } on Object {
      return false;
    }
  }

  /// Returns `true` when [zenon]'s WebSocket client is currently running, open,
  /// and already connected to [kCurrentNode].
  static bool isWebSocketConnectedToCurrentNode() =>
      isWebSocketConnectedToNode(kCurrentNode);

  /// Returns `true` when [node] is permitted for the active platform:
  /// [kEmbeddedNode] or loopback `ws://` on desktop, or an encrypted `wss://`
  /// URL with a valid host and explicit port on all platforms.
  static bool isAllowedNodeSelection(
    String? node, {
    PlatformCapabilities? capabilities,
  }) {
    if (node == null || node.isEmpty) {
      return false;
    }
    final PlatformCapabilities caps = capabilities ?? platformCapabilities;
    if (node == kEmbeddedNode) {
      return caps.supportsEmbeddedNode;
    }
    return InputValidators.isValidNodeUrl(
      node,
      allowLoopbackWs: caps.supportsEmbeddedNode,
    );
  }

  /// Returns built-in default nodes permitted for the active platform.
  ///
  /// Mobile platforms exclude [kEmbeddedNode] and loopback `ws://` endpoints
  /// from built-in defaults, and all platforms exclude remote plaintext `ws://`
  /// URLs.
  static List<String> defaultNodesForPlatform({
    PlatformCapabilities? capabilities,
  }) {
    final PlatformCapabilities caps = capabilities ?? platformCapabilities;
    return kDefaultNodes
        .where(
          (String node) => isAllowedNodeSelection(node, capabilities: caps),
        )
        .toList(growable: false);
  }

  /// Merges validated `wss://` node URLs from [assetNodes] with
  /// [fallbackNodes] (defaulting to [kDefaultPublicCommunityNodes]),
  /// deduplicating entries case-insensitively while preserving valid order.
  static List<String> mergeDefaultCommunityNodes(
    Iterable<dynamic> assetNodes, {
    Iterable<String> fallbackNodes = kDefaultPublicCommunityNodes,
  }) {
    final List<String> merged = <String>[];
    final Set<String> seen = <String>{};

    void addIfValid(dynamic raw) {
      if (raw == null) {
        return;
      }
      final String candidate = raw.toString().trim();
      if (candidate.isEmpty ||
          !InputValidators.isValidNodeUrl(candidate, allowLoopbackWs: false)) {
        return;
      }
      if (seen.add(candidate.toLowerCase())) {
        merged.add(candidate);
      }
    }

    assetNodes.forEach(addIfValid);
    fallbackNodes.forEach(addIfValid);
    return merged;
  }

  /// Resolves the first-run default node for the active platform.
  ///
  /// On desktop, returns [kEmbeddedNode]. On mobile, shuffles valid `wss://`
  /// entries from [communityNodes] (defaulting to [kDefaultCommunityNodes], or
  /// [kDefaultPublicCommunityNodes] when [kDefaultCommunityNodes] is empty) and
  /// returns the first match, or `null` if none are available.
  static String? resolveDefaultNode({
    PlatformCapabilities? capabilities,
    List<String>? communityNodes,
    Random? random,
  }) {
    final PlatformCapabilities caps = capabilities ?? platformCapabilities;
    if (caps.supportsEmbeddedNode) {
      return kEmbeddedNode;
    }

    final List<String> sourceNodes =
        communityNodes ??
        (kDefaultCommunityNodes.isNotEmpty
            ? kDefaultCommunityNodes
            : kDefaultPublicCommunityNodes);

    final List<String> candidates = sourceNodes
        .where(
          (String node) => isAllowedNodeSelection(node, capabilities: caps),
        )
        .toList();

    if (candidates.isNotEmpty) {
      candidates.shuffle(random);
      return candidates.first;
    }
    return null;
  }

  /// Resets internal WebSocket callback registration state for unit tests.
  @visibleForTesting
  static void resetWebSocketCallbackStateForTesting() {
    _wsConnectedCallbackRegistered = false;
    _wsCallbackClientIdentity = null;
    _wsSessionGeneration = 0;
    _reconnectInFlight = false;
    _retryLoopActive = false;
    _lastProbeLeftStaleConnecting = false;
    _wsDialQueue = Future<void>.value();
    _wsDialInFlight = false;
    _embeddedNodeStopCompleter = null;
    _embeddedNodeStopActiveWait = false;
    unawaited(_embeddedNodeStopSubscription?.cancel());
    _embeddedNodeStopSubscription = null;
    _embeddedNodeStopCancelFuture = null;
    wsRetryDelay = _defaultWsRetryDelay;
    isAutoNodeFailoverInFlight = false;
    _pendingOnboardingFailover = null;
    _pendingOnboardingFailoverNode = null;
    _acceptedStandaloneLocalhostConsent = null;
    debugLocalhostProbeForTesting = null;
    _lastResponseBroadcaster = null;
    _wsRetryTimer?.cancel();
    _wsRetryTimer = null;
    _wsRetryAttempt = 0;
    _nodeSyncingNotificationTimer?.cancel();
    _nodeSyncingNotificationTimer = null;
    unawaited(_unreceivedBlocksSubscription?.cancel());
    _unreceivedBlocksSubscription = null;
    _kHeight = 0;
    _invalidateNodeCaches();
    notifyNodeStateChanged();
  }

  /// Resets internal WebSocket callback registration state for unit tests.
  @visibleForTesting
  static void resetWebSocketCallbackRegistrationForTesting() =>
      resetWebSocketCallbackStateForTesting();

  /// Cancels active WebSocket subscriptions and timers, invalidates any
  /// in-flight connection/retry attempt via session generation, and optionally
  /// stops the WebSocket client when [stopClient] is `true`.
  static Future<void> resetWebSocketSession({bool stopClient = true}) async {
    _wsSessionGeneration += 1;
    _reconnectInFlight = false;
    _retryLoopActive = false;
    _lastProbeLeftStaleConnecting = false;
    _wsRetryTimer?.cancel();
    _wsRetryTimer = null;
    _wsRetryAttempt = 0;
    _nodeSyncingNotificationTimer?.cancel();
    _nodeSyncingNotificationTimer = null;
    final StreamSubscription<Map<String, dynamic>?>? sub =
        _unreceivedBlocksSubscription;
    _unreceivedBlocksSubscription = null;
    _kHeight = 0;
    _invalidateNodeCaches();
    if (stopClient) {
      _lastResponseBroadcaster = null;
      stopWebSocketClient();
    }
    if (sub != null) {
      await sub.cancel();
    }
  }

  /// Attempts a single non-retrying WebSocket connection to [url], cleanly
  /// stopping any previously running WebSocket client first so old sockets do
  /// not remain open or trigger stale `restart()` callbacks.
  ///
  /// Throws [LocalizedSyriusException] with
  /// [SyriusErrorCode.remoteNodeRequiresWss] if [url] is malformed or uses
  /// unencrypted `ws://` for a remote (or, on mobile, any) host.
  ///
  /// All live dials are serialized and generation-fenced so an older in-flight
  /// `WsClient.initialize` call can never complete after a newer node switch
  /// and hijack the active RPC client.
  static Future<bool> establishConnectionToNode(
    String url, {
    PlatformCapabilities? capabilities,
  }) async {
    final PlatformCapabilities caps = capabilities ?? platformCapabilities;
    if (!InputValidators.isValidNodeUrl(
      url,
      allowLoopbackWs: caps.supportsEmbeddedNode,
    )) {
      throw LocalizedSyriusException(SyriusErrorCode.remoteNodeRequiresWss);
    }
    final int sessionGeneration = _wsSessionGeneration;
    final Future<void> previousDial = _wsDialQueue;
    final Completer<void> currentDialDone = Completer<void>();
    _wsDialQueue = currentDialDone.future;

    try {
      await previousDial;
      if (sessionGeneration != _wsSessionGeneration) {
        return false;
      }
      final Zenon? client = zenon;
      if (client == null) {
        return false;
      }
      try {
        if (client.wsClient.status() == WebsocketStatus.running) {
          stopWebSocketClient();
        }
      } on Object catch (_) {}
      _wsDialInFlight = true;
      try {
        final bool connectionStatus = await client.wsClient.initialize(
          url,
          retry: false,
        );
        if (sessionGeneration != _wsSessionGeneration) {
          if (connectionStatus) {
            stopWebSocketClient();
          }
          return false;
        }
        _lastProbeLeftStaleConnecting = !connectionStatus;
        if (connectionStatus) {
          installCoalescingRpcClient(client);
          _invalidateNodeCaches();
        }
        return connectionStatus;
      } on Object {
        if (sessionGeneration != _wsSessionGeneration) {
          return false;
        }
        _lastProbeLeftStaleConnecting = true;
        rethrow;
      } finally {
        _wsDialInFlight = false;
      }
    } finally {
      if (!currentDialDone.isCompleted) {
        currentDialDone.complete();
      }
    }
  }

  static bool _isLoopbackHost(String host) {
    final String normalized = host.trim().toLowerCase();
    if (normalized == 'localhost' ||
        normalized == '127.0.0.1' ||
        normalized == '::1') {
      return true;
    }
    final InternetAddress? parsed = InternetAddress.tryParse(normalized);
    return parsed != null && parsed.isLoopback;
  }

  /// Returns `true` when [error] is an explicit kernel `ECONNREFUSED`
  /// (`61` on macOS/BSD, `111` on Linux, `10061` on Windows), confirming no
  /// listener is bound on the target port without needing a second TCP dial.
  static bool _isConnectionRefused(SocketException error) {
    final int? code = error.osError?.errorCode;
    return code == 61 || code == 111 || code == 10061;
  }

  static Future<bool> _defaultProbeTcpPort(
    String host,
    int port, {
    Duration timeout = const Duration(milliseconds: 500),
  }) async {
    Socket? tcpSocket;
    try {
      tcpSocket = await Socket.connect(host, port, timeout: timeout);
      return true;
    } on Object {
      return false;
    } finally {
      try {
        tcpSocket?.destroy();
      } on Object catch (_) {}
    }
  }

  static int _configuredClientChainId({SharedPrefsService? prefs}) {
    final Object? rawChainId = (prefs ?? sharedPrefsService)?.get(
      kChainIdKey,
      defaultValue: kChainIdDefaultValue,
    );
    return rawChainId is int && rawChainId > 0
        ? rawChainId
        : getChainIdentifier();
  }

  static Future<bool> _isStandaloneLocalhostDialBlocked(
    String url, {
    Future<NodeChainProbeResult> Function(String url)? probeNodeChainId,
  }) async {
    if (url != kLocalhostDefaultNodeUrl || kEmbeddedNodeRunning) {
      return false;
    }
    final int expectedChainId = _configuredClientChainId();
    final NodeChainProbeResult probe =
        await (probeNodeChainId ??
            debugLocalhostProbeForTesting ??
            probeNodeChainIdentifier)(url);
    if (probe.portOccupied || !probe.supported) {
      Logger('NodeUtils').warning(
        'initWebSocketClient: $url is occupied by a non-Zenon or unsupported '
        'listener; refusing to connect',
      );
      return true;
    }
    if (probe.reachable &&
        probe.chainId != null &&
        probe.chainId != expectedChainId &&
        !isStandaloneLocalhostChainAccepted(
          probe.chainId!,
          endpoint: url,
          clientChainId: expectedChainId,
        )) {
      Logger('NodeUtils').warning(
        'initWebSocketClient: standalone node on $url reported Chain '
        '${probe.chainId} instead of configured Chain $expectedChainId; '
        'refusing to connect',
      );
      return true;
    }
    return false;
  }

  /// Probes [node]'s frontier momentum chain identifier over an independent
  /// short-lived WebSocket connection without mutating the live [zenon]
  /// WebSocket client.
  static Future<NodeChainProbeResult> probeNodeChainIdentifier(
    String node, {
    PlatformCapabilities? capabilities,
    Duration connectTimeout = const Duration(seconds: 5),
    Duration responseTimeout = const Duration(seconds: 5),
    @visibleForTesting Future<WebSocket> Function(String url)? connectWebSocket,
    @visibleForTesting
    Future<bool> Function(String host, int port)? probeTcpPort,
  }) async {
    final PlatformCapabilities caps = capabilities ?? platformCapabilities;
    final String url = resolveWebSocketUrl(node);
    if (url.isEmpty ||
        !InputValidators.isValidNodeUrl(
          url,
          allowLoopbackWs: caps.supportsEmbeddedNode,
        )) {
      return const NodeChainProbeResult.unreachable();
    }
    final Uri uri = Uri.parse(url);

    final Stopwatch stopwatch = Stopwatch()..start();
    final int port = uri.hasPort ? uri.port : (uri.scheme == 'wss' ? 443 : 80);

    Future<NodeChainProbeResult> checkLoopbackTcpOccupied() async {
      if (!_isLoopbackHost(uri.host) ||
          (connectWebSocket != null && probeTcpPort == null)) {
        return const NodeChainProbeResult.unreachable();
      }
      final bool occupied = await (probeTcpPort ?? _defaultProbeTcpPort)(
        uri.host,
        port,
      );
      if (occupied) {
        return NodeChainProbeResult.portOccupied(
          latencyMs: stopwatch.elapsedMilliseconds,
        );
      }
      return const NodeChainProbeResult.unreachable();
    }

    WebSocket? socket;
    StreamSubscription<dynamic>? subscription;
    bool wsUpgraded = false;
    try {
      final Future<WebSocket> connectFuture =
          (connectWebSocket ?? WebSocket.connect)(url);
      final WebSocket connectedSocket;
      try {
        connectedSocket = await connectFuture.timeout(connectTimeout);
        socket = connectedSocket;
        wsUpgraded = true;
      } on TimeoutException {
        unawaited(
          connectFuture
              .then((WebSocket lateSocket) => lateSocket.close())
              .catchError((Object _) {}),
        );
        return await checkLoopbackTcpOccupied();
      } on WebSocketException {
        return NodeChainProbeResult.portOccupied(
          latencyMs: stopwatch.elapsedMilliseconds,
        );
      } on SocketException catch (error) {
        if (_isConnectionRefused(error)) {
          return const NodeChainProbeResult.unreachable();
        }
        return await checkLoopbackTcpOccupied();
      } on Object {
        return await checkLoopbackTcpOccupied();
      }

      final Completer<NodeChainProbeResult?> completer =
          Completer<NodeChainProbeResult?>();

      void completeOnce(NodeChainProbeResult? result) {
        if (!completer.isCompleted) {
          completer.complete(result);
        }
      }

      subscription = connectedSocket.listen(
        (dynamic data) {
          if (completer.isCompleted) {
            return;
          }
          try {
            final Object? decoded = json.decode(data.toString());
            if (decoded is Map<String, dynamic>) {
              if (decoded['id'] != 1) {
                return;
              }
              final Object? result = decoded['result'];
              if (result is Map<String, dynamic>) {
                final Object? cid = result['chainIdentifier'];
                if (cid is int) {
                  completeOnce(NodeChainProbeResult.probed(cid));
                  return;
                }
              }
            }
            completeOnce(const NodeChainProbeResult.unsupported());
          } on Object catch (_) {
            completeOnce(const NodeChainProbeResult.unsupported());
          }
        },
        onError: (_) => completeOnce(null),
        onDone: () => completeOnce(null),
      );

      connectedSocket.add(
        json.encode(const <String, Object>{
          'jsonrpc': '2.0',
          'id': 1,
          'method': 'ledger.getFrontierMomentum',
          'params': <Object>[],
        }),
      );

      final NodeChainProbeResult? rpcResult = await completer.future.timeout(
        responseTimeout,
        onTimeout: () => null,
      );
      if (rpcResult != null) {
        return rpcResult;
      }
      try {
        await subscription.cancel();
      } on Object catch (_) {}
      subscription = null;
      try {
        await connectedSocket.close();
      } on Object catch (_) {}
      socket = null;
      return await checkLoopbackTcpOccupied();
    } on Object catch (_) {
      try {
        await subscription?.cancel();
      } on Object catch (_) {}
      subscription = null;
      try {
        await socket?.close();
      } on Object catch (_) {}
      socket = null;
      if (wsUpgraded) {
        return await checkLoopbackTcpOccupied();
      }
      return const NodeChainProbeResult.unreachable();
    } finally {
      try {
        await subscription?.cancel();
      } on Object catch (_) {}
      try {
        await socket?.close();
      } on Object catch (_) {}
    }
  }

  /// Queries the connected node's frontier momentum chain identifier, returning
  /// `null` if the RPC request fails instead of fabricating a fallback chain
  /// ID.
  static Future<int?> tryGetNodeChainIdentifier() async {
    try {
      final Momentum value = await zenon!.ledger.getFrontierMomentum();
      return value.chainIdentifier;
    } on Object catch (e, stackTrace) {
      Logger(
        'NodeUtils',
      ).log(Level.WARNING, 'tryGetNodeChainIdentifier', e, stackTrace);
      return null;
    }
  }

  /// Queries the connected node's frontier momentum chain identifier, falling
  /// back to `1` if the request fails.
  static Future<int> getNodeChainIdentifier() async =>
      (await tryGetNodeChainIdentifier()) ?? 1;

  /// Returns `true` when an embedded node stop has been signaled and the
  /// isolate has not yet reported exit.
  static bool get isEmbeddedNodeStopPending {
    final Completer<void>? pending = _embeddedNodeStopCompleter;
    return pending != null && !pending.isCompleted;
  }

  /// Waits for any pending embedded node isolate exit up to [timeout].
  ///
  /// Returns `true` if no embedded node stop is pending or the isolate exited
  /// before [timeout]; returns `false` if the previous isolate is still
  /// stopping when [timeout] expires.
  static Future<bool> waitForPendingEmbeddedNodeStop({
    Duration timeout = _defaultEmbeddedStopTimeout,
  }) async {
    final Completer<void>? pending = _embeddedNodeStopCompleter;
    if (pending == null || pending.isCompleted) {
      final Future<void>? cancelFuture = _embeddedNodeStopCancelFuture;
      if (cancelFuture != null) {
        await cancelFuture;
      }
      return true;
    }
    bool completed = true;
    await pending.future.timeout(
      timeout,
      onTimeout: () {
        completed = false;
      },
    );
    if (completed) {
      final Future<void>? cancelFuture = _embeddedNodeStopCancelFuture;
      if (cancelFuture != null) {
        await cancelFuture;
      }
    }
    return completed;
  }

  static void _completePendingEmbeddedNodeStop(Completer<void> completer) {
    kEmbeddedNodeRunning = false;
    kEmbeddedNodeChainId = null;
    if (!completer.isCompleted) {
      completer.complete();
    }
    if (identical(_embeddedNodeStopCompleter, completer)) {
      _embeddedNodeStopCompleter = null;
      _embeddedNodeStopActiveWait = false;
      final StreamSubscription<dynamic>? sub = _embeddedNodeStopSubscription;
      _embeddedNodeStopSubscription = null;
      if (sub != null) {
        final Future<void> cancelFuture = sub.cancel();
        _embeddedNodeStopCancelFuture = cancelFuture;
        unawaited(
          cancelFuture.whenComplete(() {
            if (identical(_embeddedNodeStopCancelFuture, cancelFuture)) {
              _embeddedNodeStopCancelFuture = null;
            }
          }),
        );
      }
    }
  }

  static void _abortPendingEmbeddedNodeStop(Completer<void> completer) {
    if (identical(_embeddedNodeStopCompleter, completer)) {
      _embeddedNodeStopCompleter = null;
      _embeddedNodeStopActiveWait = false;
      final StreamSubscription<dynamic>? sub = _embeddedNodeStopSubscription;
      _embeddedNodeStopSubscription = null;
      if (sub != null) {
        unawaited(sub.cancel());
      }
    }
  }

  /// Releases wake lock and stops the embedded full node whenever
  /// [kEmbeddedNodeRunning] is `true`, regardless of [kCurrentNode].
  ///
  /// Set [isAppShutdown] to `true` only when closing the application window so
  /// node-switch notifications do not claim the app will close.
  static Future<void> closeEmbeddedNode({
    PlatformCapabilities? capabilities,
    bool isAppShutdown = false,
    @visibleForTesting bool Function()? stopNode,
    @visibleForTesting Stream<dynamic>? embeddedStoppedStream,
    @visibleForTesting Future<bool> Function()? isWakelockEnabled,
    @visibleForTesting Future<void> Function()? disableWakelock,
    @visibleForTesting Duration stopTimeout = _defaultEmbeddedStopTimeout,
  }) async {
    final PlatformCapabilities caps = capabilities ?? platformCapabilities;
    if (!caps.supportsEmbeddedNode) {
      final Completer<void>? pending = _embeddedNodeStopCompleter;
      if (pending != null) {
        _completePendingEmbeddedNodeStop(pending);
      } else {
        kEmbeddedNodeRunning = false;
        kEmbeddedNodeChainId = null;
      }
      return;
    }

    // Release WakeLock
    try {
      final bool enabled =
          await (isWakelockEnabled ?? () => WakelockPlus.enabled)();
      if (enabled) {
        unawaited((disableWakelock ?? WakelockPlus.disable)());
      }
    } on Object catch (error, stackTrace) {
      Logger('NodeUtils').log(
        Level.WARNING,
        'closeEmbeddedNode: wakelock disable failed',
        error,
        stackTrace,
      );
    }

    final Completer<void>? existingPending = _embeddedNodeStopCompleter;
    if (existingPending != null && !existingPending.isCompleted) {
      if (_embeddedNodeStopActiveWait) {
        await existingPending.future.timeout(
          stopTimeout,
          onTimeout: () {
            Logger('NodeUtils').log(
              Level.WARNING,
              'Timed out joining active embedded node stop after '
              '${stopTimeout.inSeconds}s; stop remains pending',
            );
          },
        );
        final Future<void>? cancelFuture = _embeddedNodeStopCancelFuture;
        if (existingPending.isCompleted && cancelFuture != null) {
          await cancelFuture;
        }
        return;
      }

      final Stream<dynamic>? stoppedStream =
          embeddedStoppedStream ??
          (sl.isRegistered<Stream<dynamic>>(
                instanceName: 'embeddedStoppedStream',
              )
              ? sl<Stream<dynamic>>(instanceName: 'embeddedStoppedStream')
              : null);
      if (_embeddedNodeStopSubscription == null && stoppedStream != null) {
        _embeddedNodeStopSubscription = stoppedStream.listen(
          (dynamic _) => _completePendingEmbeddedNodeStop(existingPending),
          onDone: () => _completePendingEmbeddedNodeStop(existingPending),
        );
      }
      if (_embeddedNodeStopSubscription == null) {
        _completePendingEmbeddedNodeStop(existingPending);
        final Future<void>? cancelFuture = _embeddedNodeStopCancelFuture;
        if (cancelFuture != null) {
          await cancelFuture;
        }
        return;
      }
      // Best-effort re-signal: when a stop is already pending, stopNode()
      // returning false only means the isolate already received 'stop' and
      // unregistered its IsolateNameServer port while still shutting down.
      // Keep the exit listener active and wait for embeddedStoppedStream.
      (stopNode ?? EmbeddedNode.stopNode)();
      if (existingPending.isCompleted) {
        final Future<void>? cancelFuture = _embeddedNodeStopCancelFuture;
        if (cancelFuture != null) {
          await cancelFuture;
        }
        return;
      }
      _embeddedNodeStopActiveWait = true;
      try {
        await existingPending.future.timeout(
          stopTimeout,
          onTimeout: () {
            Logger('NodeUtils').log(
              Level.WARNING,
              'Timed out waiting for embedded node isolate exit after '
              '${stopTimeout.inSeconds}s; stop remains pending',
            );
          },
        );
      } finally {
        if (identical(_embeddedNodeStopCompleter, existingPending)) {
          _embeddedNodeStopActiveWait = false;
        }
      }
      final Future<void>? cancelFuture = _embeddedNodeStopCancelFuture;
      if (existingPending.isCompleted && cancelFuture != null) {
        await cancelFuture;
      }
      return;
    }

    if (!kEmbeddedNodeRunning) {
      return;
    }

    await _stopRunningEmbeddedNode(
      isAppShutdown: isAppShutdown,
      stopNode: stopNode,
      embeddedStoppedStream: embeddedStoppedStream,
      stopTimeout: stopTimeout,
    );
  }

  static Future<void> _stopRunningEmbeddedNode({
    required bool isAppShutdown,
    required bool Function()? stopNode,
    required Stream<dynamic>? embeddedStoppedStream,
    required Duration stopTimeout,
  }) async {
    if (!kEmbeddedNodeRunning) {
      return;
    }

    final Stream<dynamic>? stoppedStream =
        embeddedStoppedStream ??
        (sl.isRegistered<Stream<dynamic>>(instanceName: 'embeddedStoppedStream')
            ? sl<Stream<dynamic>>(instanceName: 'embeddedStoppedStream')
            : null);

    // If the message is null, it means that the isolate has closed.
    final Completer<void> embeddedStoppedCompleter = Completer<void>();
    _embeddedNodeStopCompleter = embeddedStoppedCompleter;
    _embeddedNodeStopActiveWait = true;
    if (stoppedStream != null) {
      _embeddedNodeStopSubscription = stoppedStream.listen(
        (dynamic _) =>
            _completePendingEmbeddedNodeStop(embeddedStoppedCompleter),
        onDone: () =>
            _completePendingEmbeddedNodeStop(embeddedStoppedCompleter),
      );
    }

    try {
      final AppLocalizations l10n = resolveAppLocalizations();
      if (sl.isRegistered<NotificationsBloc>()) {
        try {
          await sl.get<NotificationsBloc>().addNotification(
            WalletNotification(
              title: l10n.waitingForEmbeddedNodeToStop,
              timestamp: DateTime.now().millisecondsSinceEpoch,
              details: isAppShutdown
                  ? l10n.appWillCloseAfterEmbeddedNodeStops
                  : l10n.embeddedNodeIsStopping,
              type: NotificationType.changedNode,
            ),
          );
        } on Object catch (error, stackTrace) {
          Logger('NodeUtils').log(
            Level.WARNING,
            'closeEmbeddedNode: notification failed',
            error,
            stackTrace,
          );
        }
      }

      if (embeddedStoppedCompleter.isCompleted) {
        final Future<void>? cancelFuture = _embeddedNodeStopCancelFuture;
        if (cancelFuture != null) {
          await cancelFuture;
        }
        return;
      }

      final bool stopSignaled;
      try {
        stopSignaled = (stopNode ?? EmbeddedNode.stopNode)();
      } on Object {
        _abortPendingEmbeddedNodeStop(embeddedStoppedCompleter);
        rethrow;
      }

      if (!stopSignaled || _embeddedNodeStopSubscription == null) {
        _completePendingEmbeddedNodeStop(embeddedStoppedCompleter);
        final Future<void>? cancelFuture = _embeddedNodeStopCancelFuture;
        if (cancelFuture != null) {
          await cancelFuture;
        }
        return;
      }

      await embeddedStoppedCompleter.future.timeout(
        stopTimeout,
        onTimeout: () {
          Logger('NodeUtils').log(
            Level.WARNING,
            'Timed out waiting for embedded node isolate exit after '
            '${stopTimeout.inSeconds}s; stop remains pending',
          );
        },
      );
    } finally {
      if (identical(_embeddedNodeStopCompleter, embeddedStoppedCompleter)) {
        _embeddedNodeStopActiveWait = false;
      }
    }
    final Future<void>? cancelFuture = _embeddedNodeStopCancelFuture;
    if (embeddedStoppedCompleter.isCompleted && cancelFuture != null) {
      await cancelFuture;
    }
  }

  /// Stops the active Zenon WebSocket client, ignoring errors if uninitialized.
  static void stopWebSocketClient() {
    try {
      zenon!.wsClient.stop();
    } on Object catch (_) {}
  }

  static String? _activeWebSocketUrl() {
    try {
      return zenon?.wsClient.url;
    } on Object {
      return null;
    }
  }

  static bool _shouldContinueRetryLoop({
    required int sessionGeneration,
    required String url,
    PlatformCapabilities? capabilities,
  }) {
    if (sessionGeneration != _wsSessionGeneration) {
      return false;
    }
    if (isAutoNodeFailoverInFlight) {
      return false;
    }
    if (url.isEmpty || resolveWebSocketUrl(kCurrentNode) != url) {
      return false;
    }
    final PlatformCapabilities caps = capabilities ?? platformCapabilities;
    if (!InputValidators.isValidNodeUrl(
      url,
      allowLoopbackWs: caps.supportsEmbeddedNode,
    )) {
      return false;
    }
    return true;
  }

  /// Computes the WebSocket retry backoff delay for [attempt] (0-indexed).
  ///
  /// When [kEmbeddedNodeRunning] is true (and tests have not overridden
  /// [wsRetryDelay]), uses fast exponential backoff (`200ms -> 500ms -> 1s ->
  /// 2s -> 5s`) so post-unlock startup connects immediately as soon as the
  /// embedded node opens port `35998` instead of stalling for 5 seconds.
  @visibleForTesting
  static Duration nextWebSocketRetryDelayForTesting(int attempt) =>
      _nextWebSocketRetryDelay(attempt);

  static Duration _nextWebSocketRetryDelay(int attempt) {
    if (wsRetryDelay != _defaultWsRetryDelay) {
      return wsRetryDelay;
    }
    if (kEmbeddedNodeRunning) {
      final int index = attempt < 0
          ? 0
          : (attempt >= _embeddedWsRetryBackoff.length
                ? _embeddedWsRetryBackoff.length - 1
                : attempt);
      return _embeddedWsRetryBackoff[index];
    }
    return wsRetryDelay;
  }

  static void _scheduleWebSocketRetry({
    required int sessionGeneration,
    required String url,
    PlatformCapabilities? capabilities,
  }) {
    final Duration delay = _nextWebSocketRetryDelay(_wsRetryAttempt);
    _wsRetryAttempt += 1;
    _wsRetryTimer?.cancel();
    _wsRetryTimer = Timer(delay, () {
      _wsRetryTimer = null;
      unawaited(
        _runWebSocketRetryAttempt(
          sessionGeneration: sessionGeneration,
          url: url,
          capabilities: capabilities,
        ),
      );
    });
  }

  static Future<void> _runWebSocketRetryAttempt({
    required int sessionGeneration,
    required String url,
    PlatformCapabilities? capabilities,
  }) async {
    if (!_shouldContinueRetryLoop(
      sessionGeneration: sessionGeneration,
      url: url,
      capabilities: capabilities,
    )) {
      if (sessionGeneration == _wsSessionGeneration) {
        _retryLoopActive = false;
      }
      return;
    }

    final Zenon? client = zenon;
    if (client == null) {
      if (sessionGeneration == _wsSessionGeneration) {
        _retryLoopActive = false;
      }
      return;
    }

    try {
      if (client.wsClient.status() == WebsocketStatus.running &&
          !client.wsClient.isClosed() &&
          client.wsClient.url == url) {
        _retryLoopActive = false;
        return;
      }
    } on Object catch (_) {}

    final bool localhostDialBlocked = await _isStandaloneLocalhostDialBlocked(
      url,
    );
    if (!_shouldContinueRetryLoop(
      sessionGeneration: sessionGeneration,
      url: url,
      capabilities: capabilities,
    )) {
      if (sessionGeneration == _wsSessionGeneration) {
        _retryLoopActive = false;
      }
      return;
    }
    if (localhostDialBlocked) {
      _retryLoopActive = false;
      stopWebSocketClient();
      return;
    }

    bool connected = false;
    try {
      connected = await establishConnectionToNode(
        url,
        capabilities: capabilities,
      );
    } on Object catch (_) {}

    if (!_shouldContinueRetryLoop(
      sessionGeneration: sessionGeneration,
      url: url,
      capabilities: capabilities,
    )) {
      if (connected &&
          _activeWebSocketUrl() == url &&
          resolveWebSocketUrl(kCurrentNode) != url) {
        stopWebSocketClient();
      }
      if (sessionGeneration == _wsSessionGeneration) {
        _retryLoopActive = false;
      }
      return;
    }

    if (connected) {
      _retryLoopActive = false;
      _wsRetryAttempt = 0;
      return;
    }

    _scheduleWebSocketRetry(
      sessionGeneration: sessionGeneration,
      url: url,
      capabilities: capabilities,
    );
  }

  /// Reconnects the active Zenon WebSocket client only when it is not already
  /// open and no reconnect, background retry loop, or onboarding failover is
  /// currently in flight.
  static Future<void> reconnectWebSocketIfNeeded({
    Future<void> Function()? initClient,
  }) async {
    final Zenon? client = zenon;
    final String? node = kCurrentNode;
    if (client == null || node == null || node.isEmpty) {
      return;
    }
    if (_reconnectInFlight || _retryLoopActive || isAutoNodeFailoverInFlight) {
      return;
    }
    final WebsocketStatus status = client.wsClient.status();
    final bool isConnected =
        status == WebsocketStatus.running && !client.wsClient.isClosed();
    if (isConnected) {
      return;
    }
    final int sessionGeneration = _wsSessionGeneration;
    _reconnectInFlight = true;
    try {
      await (initClient ?? initWebSocketClient)();
    } on Object catch (error, stackTrace) {
      Logger(
        'NodeUtils',
      ).log(Level.WARNING, 'reconnectWebSocketIfNeeded', error, stackTrace);
    } finally {
      if (sessionGeneration == _wsSessionGeneration) {
        _reconnectInFlight = false;
      }
    }
  }

  /// Registers connection callbacks and connects the WebSocket client to the
  /// selected node, falling back to a cancellable generation-checked retry loop
  /// if initial connect fails — unless the wallet session was torn down,
  /// [kCurrentNode] changed, onboarding failover is actively running, or a
  /// mismatched/foreign listener occupies localhost without explicit mismatch
  /// acceptance.
  static Future<void> initWebSocketClient({
    PlatformCapabilities? capabilities,
    @visibleForTesting
    Future<NodeChainProbeResult> Function(String url)? probeNodeChainId,
  }) async {
    final PlatformCapabilities caps = capabilities ?? platformCapabilities;
    final int sessionGeneration = _wsSessionGeneration;
    final String url = resolveWebSocketUrl(kCurrentNode);
    if (url.isEmpty) {
      return;
    }
    if (!InputValidators.isValidNodeUrl(
      url,
      allowLoopbackWs: caps.supportsEmbeddedNode,
    )) {
      Logger('NodeUtils').warning(
        'initWebSocketClient: refusing to dial disallowed node URL '
        '${InputValidators.redactNodeUrlForDisplay(url)}',
      );
      _retryLoopActive = false;
      stopWebSocketClient();
      return;
    }
    unawaited(addOnWebSocketConnectedCallback());
    final bool localhostDialBlocked = await _isStandaloneLocalhostDialBlocked(
      url,
      probeNodeChainId: probeNodeChainId,
    );
    if (sessionGeneration != _wsSessionGeneration ||
        resolveWebSocketUrl(kCurrentNode) != url) {
      return;
    }
    if (localhostDialBlocked) {
      _retryLoopActive = false;
      stopWebSocketClient();
      return;
    }
    final bool hadStaleProbeConnecting = _lastProbeLeftStaleConnecting;
    WebsocketStatus? statusBefore;
    try {
      statusBefore = zenon!.wsClient.status();
    } on Object catch (_) {}
    final bool wasAlreadyExternallyConnecting =
        statusBefore == WebsocketStatus.connecting &&
        !hadStaleProbeConnecting &&
        !_wsDialInFlight;
    bool connected = false;
    try {
      connected = await establishConnectionToNode(url, capabilities: caps);
    } on Object catch (_) {}
    if (sessionGeneration != _wsSessionGeneration ||
        resolveWebSocketUrl(kCurrentNode) != url) {
      if (connected &&
          _activeWebSocketUrl() == url &&
          resolveWebSocketUrl(kCurrentNode) != url) {
        stopWebSocketClient();
      }
      return;
    }
    if (!connected && !_retryLoopActive && !isAutoNodeFailoverInFlight) {
      WebsocketStatus? status;
      try {
        status = zenon!.wsClient.status();
      } on Object catch (_) {}
      if (status != WebsocketStatus.running &&
          !wasAlreadyExternallyConnecting) {
        _retryLoopActive = true;
        _wsRetryAttempt = 0;
        _lastProbeLeftStaleConnecting = false;
        _scheduleWebSocketRetry(
          sessionGeneration: sessionGeneration,
          url: url,
          capabilities: caps,
        );
      }
    }
  }

  /// Reuses an already-running WebSocket connection for the newly unlocked
  /// wallet by ensuring callbacks are registered and re-attaching ledger
  /// subscriptions, unreceived transaction lookups, and auto-receive without
  /// tearing down the underlying socket.
  static Future<void> reuseConnectedWebSocketForActiveWallet() async {
    final Zenon? client = zenon;
    if (client == null) {
      return;
    }
    installCoalescingRpcClient(client);
    if (kWalletFile != null && sl.isRegistered<ReleaseUpdateService>()) {
      sl<ReleaseUpdateService>().onWalletUnlocked();
    }
    final bool hadCallback =
        _wsConnectedCallbackRegistered &&
        identical(_wsCallbackClientIdentity, client.wsClient);
    await addOnWebSocketConnectedCallback();
    if (hadCallback) {
      unawaited(_handleWebSocketConnected(_lastResponseBroadcaster));
    }
  }

  /// Registers the callback that subscribes to ledger events and starts
  /// auto-receive whenever the WebSocket connection is established.
  ///
  /// Deduplicated per [WsClient] instance so repeated wallet unlocks/switches
  /// never stack duplicate momentum/account-block/auto-receive listeners.
  ///
  /// When the wallet is already initialized but locked (`kWalletInitCompleted`
  /// is true while `kWalletFile` is null), reconnects still re-establish
  /// ledger subscriptions and enqueue unreceived block hashes so re-unlock
  /// catches up cleanly, while signing (`autoReceive()`) waits for unlock.
  static Future<void> addOnWebSocketConnectedCallback() async {
    final Zenon client = zenon!;
    installCoalescingRpcClient(client);
    final WsClient wsClient = client.wsClient;
    if (_wsConnectedCallbackRegistered &&
        identical(_wsCallbackClientIdentity, wsClient)) {
      return;
    }
    _wsConnectedCallbackRegistered = true;
    _wsCallbackClientIdentity = wsClient;
    wsClient.addOnConnectionEstablishedCallback((
      Stream<Map<String, dynamic>?> allResponseBroadcaster,
    ) async {
      _lastResponseBroadcaster = allResponseBroadcaster;
      await _handleWebSocketConnected(allResponseBroadcaster);
    });
  }

  static Future<void> _handleWebSocketConnected(
    Stream<Map<String, dynamic>?>? allResponseBroadcaster,
  ) async {
    final int sessionGeneration = _wsSessionGeneration;
    if (!kWalletInitCompleted && kWalletFile == null) {
      return;
    }
    final String expectedUrl = resolveWebSocketUrl(kCurrentNode);
    final String? activeUrl = _activeWebSocketUrl();
    if (expectedUrl.isNotEmpty &&
        activeUrl != null &&
        activeUrl.isNotEmpty &&
        activeUrl != expectedUrl) {
      return;
    }
    // Always invalidate cached RPC / sync snapshots on every WS connect or
    // SDK auto-reconnect so stale pre-disconnect data is never served.
    invalidateCoalescingRpcCache(zenon);
    if (sl.isRegistered<NodeSyncMonitor>()) {
      sl<NodeSyncMonitor>().invalidate();
    }
    _kHeight = 0;
    try {
      final int? chainId = await tryGetNodeChainIdentifier();
      if (sessionGeneration != _wsSessionGeneration) {
        return;
      }
      final String currentExpectedUrl = resolveWebSocketUrl(kCurrentNode);
      final String? currentActiveUrl = _activeWebSocketUrl();
      if (currentExpectedUrl.isNotEmpty &&
          currentActiveUrl != null &&
          currentActiveUrl.isNotEmpty &&
          currentActiveUrl != currentExpectedUrl) {
        return;
      }
      final int configuredChainId = _configuredClientChainId();
      if (chainId != null &&
          currentExpectedUrl == kLocalhostDefaultNodeUrl &&
          !kEmbeddedNodeRunning &&
          chainId != configuredChainId &&
          !isStandaloneLocalhostChainAccepted(
            chainId,
            endpoint: currentExpectedUrl,
            clientChainId: configuredChainId,
          )) {
        Logger('NodeUtils').warning(
          '_handleWebSocketConnected: standalone localhost node reported '
          'Chain $chainId instead of configured Chain '
          '$configuredChainId; closing socket without subscribing',
        );
        stopWebSocketClient();
        return;
      }
      final int revisionBeforeChainUpdate = _connectionSnapshotRevision;
      if (chainId != null) {
        setConnectedNodeChainId(chainId);
      }
      if (_connectionSnapshotRevision == revisionBeforeChainUpdate &&
          sl.isRegistered<HtlcSwapSyncService>()) {
        sl<HtlcSwapSyncService>().notifySwapsChanged();
      }
      // Attach momentum & account-block invalidation/auto-receive listener
      // BEFORE subscribing and sweeping so no live events during the sweep
      // are missed.
      if (allResponseBroadcaster != null) {
        _initListenForUnreceivedAccountBlocks(
          allResponseBroadcaster,
          sessionGeneration: sessionGeneration,
        );
      }
      await Future.wait<void>(<Future<void>>[
        _getSubscriptionForMomentums(),
        _getSubscriptionForAllAccountEvents(),
        getUnreceivedTransactions(),
      ]);
      if (sessionGeneration != _wsSessionGeneration) {
        return;
      }

      if (kWalletFile != null) {
        if (sl.isRegistered<AutoReceiveTxWorker>()) {
          unawaited(sl<AutoReceiveTxWorker>().autoReceive());
        }
        if (sl.isRegistered<ReleaseUpdateService>()) {
          sl<ReleaseUpdateService>().onWalletUnlocked();
        }
        _nodeSyncingNotificationTimer?.cancel();
        _nodeSyncingNotificationTimer = Timer(const Duration(seconds: 30), () {
          if (kWalletFile != null &&
              sessionGeneration == _wsSessionGeneration) {
            unawaited(NotificationUtils.sendNodeSyncingNotification());
          }
        });
      }
    } on Object catch (e, stackTrace) {
      Logger(
        'NodeUtils',
      ).log(Level.WARNING, '_handleWebSocketConnected', e, stackTrace);
    }
  }

  static bool _isAutoReceiveEnabled() =>
      (sharedPrefsService?.get(
            kAutoReceiveKey,
            defaultValue: kAutoReceiveDefaultValue,
          )
          as bool?) ??
      kAutoReceiveDefaultValue;

  /// Fetches any unreceived transactions (when the WebSocket client is
  /// running) and triggers [AutoReceiveTxWorker.autoReceive] after
  /// re-unlocking an already-initialized wallet session.
  static Future<void> catchUpAutoReceiveAfterUnlock() async {
    if (kWalletFile == null) {
      return;
    }
    if (sl.isRegistered<ReleaseUpdateService>()) {
      sl<ReleaseUpdateService>().onWalletUnlocked();
    }
    final int sessionGeneration = _wsSessionGeneration;
    try {
      if (zenon != null &&
          zenon!.wsClient.status() == WebsocketStatus.running) {
        await getUnreceivedTransactions();
      }
    } on Object catch (e, stackTrace) {
      Logger(
        'NodeUtils',
      ).log(Level.WARNING, 'catchUpAutoReceiveAfterUnlock', e, stackTrace);
    }
    if (sessionGeneration != _wsSessionGeneration || kWalletFile == null) {
      return;
    }
    if (sl.isRegistered<AutoReceiveTxWorker>()) {
      unawaited(sl<AutoReceiveTxWorker>().autoReceive());
    }
  }

  /// Fetches and queues unreceived transactions for every wallet address using
  /// bounded parallel read RPCs while keeping downstream signing sequential.
  ///
  /// Skips the entire RPC sweep when auto-receive is disabled.
  static Future<void> getUnreceivedTransactions() async {
    if (!_isAutoReceiveEnabled()) {
      return;
    }
    final int sessionGeneration = _wsSessionGeneration;
    final List<String> addresses = kDefaultAddressList
        .whereType<String>()
        .where((String address) => address.isNotEmpty)
        .toList(growable: false);
    for (
      int start = 0;
      start < addresses.length;
      start += _unreceivedFetchConcurrency
    ) {
      if (sessionGeneration != _wsSessionGeneration) {
        return;
      }
      final int end = min(
        start + _unreceivedFetchConcurrency,
        addresses.length,
      );
      await Future.wait<void>(<Future<void>>[
        for (int i = start; i < end; i += 1)
          getUnreceivedTransactionsByAddress(Address.parse(addresses[i])),
      ]);
    }
  }

  /// Fetches unreceived account blocks for [address] and enqueues them when
  /// auto-receive is enabled.
  static Future<void> getUnreceivedTransactionsByAddress(
    Address address,
  ) async {
    if (!_isAutoReceiveEnabled()) {
      return;
    }
    final int sessionGeneration = _wsSessionGeneration;
    final List<AccountBlock> unreceivedBlocks =
        (await zenon!.ledger.getUnreceivedBlocksByAddress(address)).list!;
    if (sessionGeneration != _wsSessionGeneration) {
      return;
    }

    if (unreceivedBlocks.isNotEmpty) {
      for (final AccountBlock unreceivedBlock in unreceivedBlocks) {
        if (sessionGeneration != _wsSessionGeneration) {
          return;
        }
        if (_isAutoReceiveEnabled()) {
          unawaited(sl<AutoReceiveTxWorker>().addHash(unreceivedBlock.hash));
        }
      }
    }
  }

  /// Checks whether the local system clock differs significantly from the
  /// synced node's frontier momentum timestamp and notifies with
  /// [warningMessage].
  static Future<void> checkForLocalTimeDiscrepancy(
    String warningMessage,
  ) async {
    const Duration maxAllowedDiscrepancy = Duration(minutes: 5);
    try {
      final Zenon activeZenon = zenon!;
      final SyncInfo syncInfo =
          sl.isRegistered<NodeSyncMonitor>() &&
              identical(sl<NodeSyncMonitor>().zenon, activeZenon)
          ? await sl<NodeSyncMonitor>().fetch()
          : await activeZenon.stats.syncInfo();
      final bool nodeIsSynced =
          syncInfo.state == SyncState.syncDone ||
          (syncInfo.targetHeight > 0 &&
              syncInfo.currentHeight > 0 &&
              (syncInfo.targetHeight - syncInfo.currentHeight) < 20);
      if (nodeIsSynced) {
        final int frontierTime =
            (await activeZenon.ledger.getFrontierMomentum()).timestamp;
        final int timeDifference = (frontierTime - DateTime.now().unixTimestamp)
            .abs();
        if (timeDifference > maxAllowedDiscrepancy.inSeconds) {
          await NotificationUtils.sendNotificationError(
            Exception('Local time discrepancy detected.'),
            warningMessage,
          );
        }
      }
    } on Object catch (e, stackTrace) {
      Logger(
        'NodeUtils',
      ).log(Level.WARNING, 'checkForLocalTimeDiscrepancy', e, stackTrace);
    }
  }

  static void _initListenForUnreceivedAccountBlocks(
    Stream<Map<String, dynamic>?> broadcaster, {
    required int sessionGeneration,
  }) {
    unawaited(_unreceivedBlocksSubscription?.cancel());
    _unreceivedBlocksSubscription = broadcaster.listen((
      Map<String, dynamic>? event,
    ) {
      if (sessionGeneration != _wsSessionGeneration ||
          event == null ||
          !event.containsKey('method') ||
          event['method'] != 'ledger.subscription') {
        return;
      }
      final Map<dynamic, dynamic> params =
          event['params'] as Map<dynamic, dynamic>;
      final List<dynamic> results = params['result'] as List<dynamic>;
      if (results.isEmpty) {
        return;
      }

      final bool autoReceiveEnabled = _isAutoReceiveEnabled();
      bool walletAddressTouched = false;
      for (int i = 0; i < results.length; i += 1) {
        final Map<dynamic, dynamic> tx = results[i] as Map<dynamic, dynamic>;
        final bool isWalletRecipient =
            tx.containsKey('toAddress') &&
            kDefaultAddressList.contains(tx['toAddress']);
        final bool isWalletSender =
            tx.containsKey('address') &&
            kDefaultAddressList.contains(tx['address']);
        if (isWalletRecipient || isWalletSender) {
          walletAddressTouched = true;
        }
        if (autoReceiveEnabled &&
            isWalletRecipient &&
            sl.isRegistered<AutoReceiveTxWorker>()) {
          final Hash hash = Hash.parse(tx['hash'] as String);
          unawaited(sl<AutoReceiveTxWorker>().addHash(hash));
        }
      }
      if (walletAddressTouched) {
        invalidateCoalescingRpcCache(zenon);
      }

      final Map<dynamic, dynamic> result =
          results.first as Map<dynamic, dynamic>;
      final Object? height = result['height'];
      if (!result.containsKey('blockType') &&
          height is int &&
          (_kHeight == 0 || height >= _kHeight + 1)) {
        _kHeight = height;
        invalidateCoalescingRpcCache(zenon);
        if (autoReceiveEnabled &&
            sl.isRegistered<AutoReceiveTxWorker>() &&
            sl<AutoReceiveTxWorker>().pool.isNotEmpty &&
            kWalletFile != null) {
          unawaited(sl<AutoReceiveTxWorker>().autoReceive());
        }
      }
    });
  }

  static Future<void> _getSubscriptionForMomentums() =>
      zenon!.subscribe.toMomentums();

  static Future<void> _getSubscriptionForAllAccountEvents() =>
      zenon!.subscribe.toAllAccountBlocks();

  static bool _isDisallowedPlaintextWsNode(
    String rawUrl, {
    required PlatformCapabilities capabilities,
  }) {
    if (rawUrl.isEmpty || rawUrl != rawUrl.trim() || rawUrl.contains('@')) {
      return false;
    }
    final Uri? uri = Uri.tryParse(rawUrl);
    if (uri == null || uri.scheme.toLowerCase() != 'ws') {
      return false;
    }
    // Classify as plaintext ws:// only when upgrading the scheme to wss://
    // produces an otherwise valid node URL (no embedded credentials, path,
    // query, fragment, or invalid host/port).
    final Uri upgraded = uri.replace(scheme: 'wss');
    return InputValidators.isValidNodeUrl(
      upgraded.toString(),
      allowLoopbackWs: capabilities.supportsEmbeddedNode,
    );
  }

  static Future<void> _notifyReplacedDisallowedNode({
    required String replacedNode,
    required String fallbackNode,
    required PlatformCapabilities capabilities,
  }) async {
    final String redactedReplacedNode = InputValidators.redactNodeUrlForDisplay(
      replacedNode,
    );
    final String redactedFallbackNode = fallbackNode == kEmbeddedNode
        ? fallbackNode
        : InputValidators.redactNodeUrlForDisplay(fallbackNode);
    final bool isPlaintextWs = _isDisallowedPlaintextWsNode(
      replacedNode,
      capabilities: capabilities,
    );
    Logger('NodeUtils').warning(
      isPlaintextWs
          ? 'Replaced disallowed plaintext saved node $redactedReplacedNode '
                'with $redactedFallbackNode (remote nodes must use encrypted '
                'wss://)'
          : 'Replaced invalid or unsupported saved node $redactedReplacedNode '
                'with $redactedFallbackNode (node URLs must include only '
                'scheme, host, and port without credentials or paths)',
    );
    if (!sl.isRegistered<NotificationsBloc>()) {
      return;
    }
    final AppLocalizations l10n = resolveAppLocalizations();
    try {
      await sl.get<NotificationsBloc>().addNotification(
        WalletNotification(
          title: l10n.savedNodeReplaced,
          timestamp: DateTime.now().millisecondsSinceEpoch,
          details: isPlaintextWs
              ? l10n.savedNodeReplacedRequiresWss(
                  redactedReplacedNode,
                  redactedFallbackNode,
                )
              : l10n.savedNodeReplacedInvalidFormat(
                  redactedReplacedNode,
                  redactedFallbackNode,
                ),
          type: NotificationType.changedNode,
        ),
      );
    } on Object catch (error, stackTrace) {
      Logger(
        'NodeUtils',
      ).log(Level.WARNING, '_notifyReplacedDisallowedNode', error, stackTrace);
    }
  }

  /// Loads persisted user node URLs from Hive into [kDbNodes], pruning any
  /// persisted remote plaintext `ws://` or malformed entries.
  static Future<void> loadDbNodes({PlatformCapabilities? capabilities}) async {
    final PlatformCapabilities caps = capabilities ?? platformCapabilities;
    if (!Hive.isBoxOpen(kNodesBox)) {
      await Hive.openBox<String>(kNodesBox);
    }
    final Box<String> nodesBox = Hive.box<String>(kNodesBox);
    final List<dynamic> invalidKeys = <dynamic>[];
    for (final dynamic key in nodesBox.keys) {
      final String? value = nodesBox.get(key);
      if (value == null ||
          (value != kEmbeddedNode && !InputValidators.isValidNodeUrl(value))) {
        invalidKeys.add(key);
      }
    }
    if (invalidKeys.isNotEmpty) {
      await nodesBox.deleteAll(invalidKeys);
      Logger('NodeUtils').warning(
        'loadDbNodes: removed ${invalidKeys.length} disallowed custom '
        'node entr${invalidKeys.length == 1 ? 'y' : 'ies'}',
      );
    }
    if (kDbNodes.isNotEmpty) {
      kDbNodes.clear();
    }
    kDbNodes.addAll(
      nodesBox.values.where(
        (String node) => isAllowedNodeSelection(node, capabilities: caps),
      ),
    );
    // Handle the case in which some default nodes were deleted
    // so they can't be found in the cache
    final String? currentNode = kCurrentNode;
    if (currentNode != null &&
        isAllowedNodeSelection(currentNode, capabilities: caps) &&
        !kDefaultNodes.contains(currentNode) &&
        !kDefaultCommunityNodes.contains(currentNode) &&
        !kDefaultPublicCommunityNodes.contains(currentNode) &&
        !kDbNodes.contains(currentNode)) {
      kDefaultNodes.add(currentNode);
    }
  }

  /// Ensures a node is configured (defaulting to [kEmbeddedNode] on desktop
  /// or a shuffled `wss://` community node on mobile), migrates any
  /// disallowed persisted remote `ws://` selection to the platform default
  /// with a user-visible notification, and starts the embedded node if
  /// selected on desktop and not yet running.
  static Future<void> ensureSelectedNodeStarted({
    PlatformCapabilities? capabilities,
    @visibleForTesting Future<void> Function()? startNode,
  }) async {
    final PlatformCapabilities caps = capabilities ?? platformCapabilities;
    final String? persistedNode =
        sharedPrefsService?.get(kSelectedNodeKey) as String?;
    String? selectedNode = (kCurrentNode != null && kCurrentNode!.isNotEmpty)
        ? kCurrentNode
        : (persistedNode != null && persistedNode.isNotEmpty)
        ? persistedNode
        : null;
    String? replacedInsecureNode;
    if (selectedNode != null &&
        selectedNode.isNotEmpty &&
        !isAllowedNodeSelection(selectedNode, capabilities: caps)) {
      if (selectedNode != kEmbeddedNode) {
        replacedInsecureNode = selectedNode;
      }
      selectedNode = resolveDefaultNode(capabilities: caps);
    }
    if (!caps.supportsEmbeddedNode) {
      selectedNode ??= resolveDefaultNode(capabilities: caps);
      setCurrentNode(selectedNode);
      if (selectedNode != null &&
          (persistedNode == null ||
              persistedNode.isEmpty ||
              !isAllowedNodeSelection(persistedNode, capabilities: caps))) {
        try {
          await sharedPrefsService?.put(kSelectedNodeKey, selectedNode);
        } on Object catch (_) {}
      }
      if (replacedInsecureNode != null && selectedNode != null) {
        await _notifyReplacedDisallowedNode(
          replacedNode: replacedInsecureNode,
          fallbackNode: selectedNode,
          capabilities: caps,
        );
      }
      return;
    }

    selectedNode ??= kEmbeddedNode;
    setCurrentNode(selectedNode);
    if (persistedNode == null ||
        persistedNode.isEmpty ||
        !isAllowedNodeSelection(persistedNode, capabilities: caps)) {
      try {
        await sharedPrefsService?.put(kSelectedNodeKey, selectedNode);
      } on Object catch (_) {}
    }
    if (replacedInsecureNode != null) {
      await _notifyReplacedDisallowedNode(
        replacedNode: replacedInsecureNode,
        fallbackNode: selectedNode,
        capabilities: caps,
      );
    }

    if (selectedNode == kEmbeddedNode && !kEmbeddedNodeRunning) {
      await (startNode ?? setNode)();
    }
  }

  /// Restores the saved node selection into [kCurrentNode] and starts the
  /// embedded full node when selected and not already reachable on desktop.
  ///
  /// Any saved remote plaintext `ws://` or malformed selection is replaced
  /// with the platform default, persisted to [kSelectedNodeKey], and surfaced
  /// via a wallet notification.
  ///
  /// On mobile platforms, embedded node selection is rejected and first-run
  /// startup defaults to a shuffled `wss://` community node without enabling
  /// permanent wake locks.
  static Future<void> setNode({
    PlatformCapabilities? capabilities,
    List<String>? communityNodes,
    Random? random,
    @visibleForTesting Directory? embeddedRootDir,
    @visibleForTesting Future<void> Function(int chainId)? prepareConfig,
    @visibleForTesting
    Future<NodeChainProbeResult> Function(String url)? probeNodeChainId,
    @visibleForTesting Future<bool> Function(String url)? establishConnection,
    @visibleForTesting Future<void> Function()? spawnEmbeddedNode,
    @visibleForTesting Future<bool> Function()? isWakelockEnabled,
    @visibleForTesting Future<void> Function()? enableWakelock,
    @visibleForTesting Duration? embeddedStopWaitTimeout,
  }) async {
    final PlatformCapabilities caps = capabilities ?? platformCapabilities;
    final String? savedNode = sharedPrefsService!.get(kSelectedNodeKey);

    if (!caps.supportsEmbeddedNode) {
      if (savedNode == null ||
          savedNode.isEmpty ||
          !isAllowedNodeSelection(savedNode, capabilities: caps)) {
        final String? mobileDefault = resolveDefaultNode(
          capabilities: caps,
          communityNodes: communityNodes,
          random: random,
        );
        setCurrentNode(mobileDefault);
        if (mobileDefault != null) {
          await sharedPrefsService!.put(kSelectedNodeKey, mobileDefault);
          if (savedNode != null &&
              savedNode.isNotEmpty &&
              savedNode != kEmbeddedNode) {
            await _notifyReplacedDisallowedNode(
              replacedNode: savedNode,
              fallbackNode: mobileDefault,
              capabilities: caps,
            );
          }
        }
      } else {
        setCurrentNode(savedNode);
      }
      return;
    }

    String? effectiveNode = savedNode;
    if (effectiveNode != null &&
        effectiveNode.isNotEmpty &&
        !isAllowedNodeSelection(effectiveNode, capabilities: caps)) {
      final String replacedNode = effectiveNode;
      final String? fallbackNode = resolveDefaultNode(
        capabilities: caps,
        communityNodes: communityNodes,
        random: random,
      );
      effectiveNode = fallbackNode;
      if (fallbackNode != null) {
        try {
          await sharedPrefsService!.put(kSelectedNodeKey, fallbackNode);
        } on Object catch (error, stackTrace) {
          Logger('NodeUtils').log(
            Level.WARNING,
            'setNode: failed to persist replacement node',
            error,
            stackTrace,
          );
        }
        await _notifyReplacedDisallowedNode(
          replacedNode: replacedNode,
          fallbackNode: fallbackNode,
          capabilities: caps,
        );
      }
    }

    setCurrentNode(effectiveNode);

    if (effectiveNode == kEmbeddedNode) {
      if (isEmbeddedNodeStopPending) {
        final bool previousStopFinished = embeddedStopWaitTimeout != null
            ? await waitForPendingEmbeddedNodeStop(
                timeout: embeddedStopWaitTimeout,
              )
            : await waitForPendingEmbeddedNodeStop();
        if (!previousStopFinished) {
          return;
        }
      }
      if (!kEmbeddedNodeRunning) {
        final Object? rawChainId = sharedPrefsService?.get(
          kChainIdKey,
          defaultValue: kChainIdDefaultValue,
        );
        final int targetChainId = rawChainId is int && rawChainId > 0
            ? rawChainId
            : getChainIdentifier();

        // Probe localhost before connecting so startup reuses a standalone
        // node ONLY when its frontier chain matches targetChainId, and never
        // binds a wrong-chain node or spawns a conflicting embedded isolate.
        final Future<NodeChainProbeResult> Function(String url) probeLocalhost =
            probeNodeChainId ??
            (String url) =>
                NodeUtils.probeNodeChainIdentifier(url, capabilities: caps);
        final NodeChainProbeResult probe = await probeLocalhost(
          kLocalhostDefaultNodeUrl,
        );
        if (probe.supported && probe.reachable && probe.chainId != null) {
          if (probe.chainId == targetChainId ||
              isStandaloneLocalhostChainAccepted(
                probe.chainId!,
                clientChainId: targetChainId,
              )) {
            bool connected = false;
            try {
              connected =
                  await (establishConnection ??
                      (String url) => NodeUtils.establishConnectionToNode(
                        url,
                        capabilities: caps,
                      ))(kLocalhostDefaultNodeUrl);
            } on Object catch (error, stackTrace) {
              Logger('NodeUtils').log(
                Level.WARNING,
                'setNode: live dial to $kLocalhostDefaultNodeUrl failed after '
                'matching probe',
                error,
                stackTrace,
              );
              connected = false;
            }
            if (connected) {
              return;
            }
            // Standalone node may have exited between probe and live dial;
            // re-probe localhost to decide whether to launch bundled node.
            final NodeChainProbeResult reprobe = await probeLocalhost(
              kLocalhostDefaultNodeUrl,
            );
            if (reprobe.reachable ||
                reprobe.portOccupied ||
                !reprobe.supported) {
              Logger('NodeUtils').warning(
                'setNode: live dial to $kLocalhostDefaultNodeUrl failed and '
                're-probe indicates localhost is still occupied ($reprobe); '
                'leaving wallet disconnected without spawning embedded node',
              );
              kEmbeddedNodeRunning = false;
              kEmbeddedNodeChainId = null;
              return;
            }
          } else {
            Logger('NodeUtils').warning(
              'setNode: standalone node on $kLocalhostDefaultNodeUrl reported '
              'Chain ${probe.chainId} instead of configured Chain '
              '$targetChainId; leaving wallet disconnected without spawning '
              'embedded node',
            );
            kEmbeddedNodeRunning = false;
            kEmbeddedNodeChainId = null;
            return;
          }
        } else if (probe.portOccupied || !probe.supported) {
          Logger('NodeUtils').warning(
            'setNode: $kLocalhostDefaultNodeUrl is already occupied by a '
            'foreign or unsupported listener; leaving wallet disconnected '
            'without spawning embedded node',
          );
          kEmbeddedNodeRunning = false;
          kEmbeddedNodeChainId = null;
          return;
        }

        try {
          if (prepareConfig != null) {
            await prepareConfig(targetChainId);
          } else {
            await EmbeddedNodeStorage.prepareConfigForChain(
              targetChainId,
              prefs: sharedPrefsService,
              rootDir: embeddedRootDir,
            );
          }
        } on Object catch (error, stackTrace) {
          Logger('NodeUtils').log(
            Level.WARNING,
            'setNode: skipping embedded node launch for Chain $targetChainId '
            'because embedded node config is missing, invalid, or protected',
            error,
            stackTrace,
          );
          kEmbeddedNodeRunning = false;
          kEmbeddedNodeChainId = null;
          return;
        }

        try {
          await clearAcceptedStandaloneLocalhostChainId();
        } on Object catch (error, stackTrace) {
          Logger('NodeUtils').log(
            Level.WARNING,
            'setNode: failed to clear persisted standalone localhost chain '
            'consent; continuing with in-memory consent invalidated',
            error,
            stackTrace,
          );
        }

        // Acquire WakeLock
        try {
          final bool wakelockOn =
              await (isWakelockEnabled ?? () => WakelockPlus.enabled)();
          if (!wakelockOn) {
            unawaited((enableWakelock ?? WakelockPlus.enable)());
          }
        } on Object catch (error, stackTrace) {
          Logger('NodeUtils').log(
            Level.WARNING,
            'setNode: wakelock enable failed',
            error,
            stackTrace,
          );
        }
        // Initialize local full node with bundled provenance manifest for
        // runtime SHA-256 verification before DynamicLibrary.open.
        if (spawnEmbeddedNode != null) {
          await spawnEmbeddedNode();
        } else {
          final String manifestJson =
              await EmbeddedNode.loadBundledManifestJson();
          await Isolate.spawn(
            EmbeddedNode.runNode,
            <String>[manifestJson],
            onExit: sl<ReceivePort>(
              instanceName: 'embeddedStoppedPort',
            ).sendPort,
            debugName: 'EmbeddedNodeIsolate',
          );
        }

        kEmbeddedNodeRunning = true;
        kEmbeddedNodeChainId = targetChainId;
      }
    }
  }
}
