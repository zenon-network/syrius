import 'dart:async';
import 'dart:isolate';
import 'dart:math';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:hive_ce/hive_ce.dart';
import 'package:logging/logging.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:zenon_syrius_wallet_flutter/embedded_node/embedded_node.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/model/model.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/input_validators.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notification_utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

int _kHeight = 0;

/// Utilities for managing embedded and remote Zenon node connections.
class NodeUtils {
  static bool _wsConnectedCallbackRegistered = false;
  static Object? _wsCallbackClientIdentity;
  static int _wsSessionGeneration = 0;
  static StreamSubscription<Map<String, dynamic>?>?
  _unreceivedBlocksSubscription;
  static Stream<Map<String, dynamic>?>? _lastResponseBroadcaster;
  static Timer? _nodeSyncingNotificationTimer;
  static bool _reconnectInFlight = false;
  static bool _retryLoopActive = false;
  static bool _lastProbeLeftStaleConnecting = false;
  static Future<void> Function()? _pendingOnboardingFailover;
  static String? _pendingOnboardingFailoverNode;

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
  /// and already connected to [kCurrentNode].
  static bool isWebSocketConnectedToCurrentNode() {
    final Zenon? client = zenon;
    if (client == null) {
      return false;
    }
    final String targetUrl = resolveWebSocketUrl(kCurrentNode);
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

  /// Returns built-in default nodes permitted for the active platform.
  ///
  /// Mobile platforms exclude [kEmbeddedNode] and [kLocalhostDefaultNodeUrl]
  /// from built-in defaults.
  static List<String> defaultNodesForPlatform({
    PlatformCapabilities? capabilities,
  }) {
    final PlatformCapabilities caps = capabilities ?? platformCapabilities;
    if (!caps.supportsEmbeddedNode) {
      return kDefaultNodes
          .where(
            (String node) =>
                node != kEmbeddedNode && node != kLocalhostDefaultNodeUrl,
          )
          .toList(growable: false);
    }
    return List<String>.of(kDefaultNodes);
  }

  /// Merges validated node URLs from [assetNodes] with [fallbackNodes]
  /// (defaulting to [kDefaultPublicCommunityNodes]), deduplicating entries
  /// case-insensitively while preserving valid order.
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
      if (candidate.isEmpty || InputValidators.node(candidate) != null) {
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
  /// returns the first match, falling back to any other valid non-embedded
  /// community node or `null` if none are available.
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
          (String node) =>
              node != kEmbeddedNode &&
              node != kLocalhostDefaultNodeUrl &&
              InputValidators.node(node) == null,
        )
        .toList();

    final List<String> secureNodes = candidates
        .where((String node) => node.toLowerCase().startsWith('wss://'))
        .toList();
    if (secureNodes.isNotEmpty) {
      secureNodes.shuffle(random);
      return secureNodes.first;
    }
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
    isAutoNodeFailoverInFlight = false;
    _pendingOnboardingFailover = null;
    _pendingOnboardingFailoverNode = null;
    _lastResponseBroadcaster = null;
    _nodeSyncingNotificationTimer?.cancel();
    _nodeSyncingNotificationTimer = null;
    unawaited(_unreceivedBlocksSubscription?.cancel());
    _unreceivedBlocksSubscription = null;
    _kHeight = 0;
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
    _nodeSyncingNotificationTimer?.cancel();
    _nodeSyncingNotificationTimer = null;
    final StreamSubscription<Map<String, dynamic>?>? sub =
        _unreceivedBlocksSubscription;
    _unreceivedBlocksSubscription = null;
    if (sub != null) {
      await sub.cancel();
    }
    _kHeight = 0;
    if (stopClient) {
      _lastResponseBroadcaster = null;
      stopWebSocketClient();
    }
  }

  /// Attempts a single non-retrying WebSocket connection to [url].
  static Future<bool> establishConnectionToNode(String url) async {
    try {
      final bool connectionStatus = await zenon!.wsClient.initialize(
        url,
        retry: false,
      );
      _lastProbeLeftStaleConnecting = !connectionStatus;
      return connectionStatus;
    } on Object {
      _lastProbeLeftStaleConnecting = true;
      rethrow;
    }
  }

  /// Queries the connected node's frontier momentum chain identifier, falling
  /// back to `1` if the request fails.
  static Future<int> getNodeChainIdentifier() async {
    int nodeChainId = 1;
    try {
      await zenon!.ledger.getFrontierMomentum().then((Momentum value) {
        nodeChainId = value.chainIdentifier;
      });
    } on Object catch (e, stackTrace) {
      Logger(
        'NodeUtils',
      ).log(Level.WARNING, 'getNodeChainIdentifier', e, stackTrace);
    }
    return nodeChainId;
  }

  /// Releases wake lock and stops the embedded full node if it is running.
  static Future<void> closeEmbeddedNode({
    PlatformCapabilities? capabilities,
  }) async {
    final PlatformCapabilities caps = capabilities ?? platformCapabilities;
    if (!caps.supportsEmbeddedNode) {
      kEmbeddedNodeRunning = false;
      return;
    }

    // Release WakeLock
    if (await WakelockPlus.enabled) {
      unawaited(WakelockPlus.disable());
    }

    if (kCurrentNode == kLocalhostDefaultNodeUrl ||
        kCurrentNode == kEmbeddedNode) {
      if (kEmbeddedNodeRunning) {
        await sl.get<NotificationsBloc>().addNotification(
          WalletNotification(
            title: 'Waiting for Embedded Node to stop',
            timestamp: DateTime.now().millisecondsSinceEpoch,
            details:
                'The app will close after the Embedded Node has been '
                'stopped',
            type: NotificationType.changedNode,
          ),
        );

        // If the message is null, it means that the isolate has closed
        final Completer<void> embeddedStoppedCompleter = Completer<void>();
        sl<Stream<dynamic>>(instanceName: 'embeddedStoppedStream').listen((
          dynamic message,
        ) {
          kEmbeddedNodeRunning = false;
          embeddedStoppedCompleter.complete();
        });

        if (EmbeddedNode.stopNode()) {
          await embeddedStoppedCompleter.future;
        } else {
          kEmbeddedNodeRunning = false;
          embeddedStoppedCompleter.complete();
        }
      }
    }
  }

  /// Stops the active Zenon WebSocket client, ignoring errors if uninitialized.
  static void stopWebSocketClient() {
    try {
      zenon!.wsClient.stop();
    } on Object catch (_) {}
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
  /// selected node, falling back to background retries if initial connect
  /// fails — unless the wallet session was torn down while connecting or
  /// onboarding failover is actively running.
  static Future<void> initWebSocketClient() async {
    final int sessionGeneration = _wsSessionGeneration;
    unawaited(addOnWebSocketConnectedCallback());
    final String url = resolveWebSocketUrl(kCurrentNode);
    final bool hadStaleProbeConnecting = _lastProbeLeftStaleConnecting;
    WebsocketStatus? statusBefore;
    try {
      statusBefore = zenon!.wsClient.status();
    } on Object catch (_) {}
    final bool wasAlreadyExternallyConnecting =
        statusBefore == WebsocketStatus.connecting && !hadStaleProbeConnecting;
    bool connected = false;
    try {
      connected = await establishConnectionToNode(url);
    } on Object catch (_) {}
    if (sessionGeneration != _wsSessionGeneration) {
      return;
    }
    if (!connected && !_retryLoopActive && !isAutoNodeFailoverInFlight) {
      final WebsocketStatus status = zenon!.wsClient.status();
      if (status != WebsocketStatus.running &&
          !wasAlreadyExternallyConnecting) {
        _retryLoopActive = true;
        _lastProbeLeftStaleConnecting = false;
        unawaited(
          zenon!.wsClient.initialize(url).whenComplete(() {
            if (sessionGeneration == _wsSessionGeneration) {
              _retryLoopActive = false;
            }
          }),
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
    final WsClient wsClient = zenon!.wsClient;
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
    try {
      final int chainId = await getNodeChainIdentifier();
      if (sessionGeneration != _wsSessionGeneration) {
        return;
      }
      kNodeChainId = chainId;
      await _getSubscriptionForMomentums();
      if (sessionGeneration != _wsSessionGeneration) {
        return;
      }
      await _getSubscriptionForAllAccountEvents();
      if (sessionGeneration != _wsSessionGeneration) {
        return;
      }
      await getUnreceivedTransactions();
      if (sessionGeneration != _wsSessionGeneration) {
        return;
      }

      if (allResponseBroadcaster != null) {
        _initListenForUnreceivedAccountBlocks(allResponseBroadcaster);
      }

      if (kWalletFile != null) {
        if (sl.isRegistered<AutoReceiveTxWorker>()) {
          unawaited(sl<AutoReceiveTxWorker>().autoReceive());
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

  /// Fetches any unreceived transactions (when the WebSocket client is
  /// running) and triggers [AutoReceiveTxWorker.autoReceive] after
  /// re-unlocking an already-initialized wallet session.
  static Future<void> catchUpAutoReceiveAfterUnlock() async {
    if (kWalletFile == null) {
      return;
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

  /// Fetches and queues unreceived transactions for every wallet address.
  static Future<void> getUnreceivedTransactions() async {
    final int sessionGeneration = _wsSessionGeneration;
    final List<String> addresses = kDefaultAddressList
        .whereType<String>()
        .where((String address) => address.isNotEmpty)
        .toList(growable: false);
    for (final String address in addresses) {
      if (sessionGeneration != _wsSessionGeneration) {
        return;
      }
      await getUnreceivedTransactionsByAddress(Address.parse(address));
    }
  }

  /// Fetches unreceived account blocks for [address] and enqueues them when
  /// auto-receive is enabled.
  static Future<void> getUnreceivedTransactionsByAddress(
    Address address,
  ) async {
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
        if (sharedPrefsService!.get(
          kAutoReceiveKey,
          defaultValue: kAutoReceiveDefaultValue,
        )) {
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
      final SyncInfo syncInfo = await zenon!.stats.syncInfo();
      final bool nodeIsSynced =
          syncInfo.state == SyncState.syncDone ||
          (syncInfo.targetHeight > 0 &&
              syncInfo.currentHeight > 0 &&
              (syncInfo.targetHeight - syncInfo.currentHeight) < 20);
      if (nodeIsSynced) {
        final int frontierTime =
            (await zenon!.ledger.getFrontierMomentum()).timestamp;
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
    Stream<Map<String, dynamic>?> broadcaster,
  ) {
    unawaited(_unreceivedBlocksSubscription?.cancel());
    _unreceivedBlocksSubscription = broadcaster.listen((
      Map<String, dynamic>? event,
    ) {
      // Only process unreceived account blocks when autoReceive is enabled
      if (event != null &&
          event.containsKey('method') &&
          event['method'] == 'ledger.subscription' &&
          (sharedPrefsService!.get(
                kAutoReceiveKey,
                defaultValue: kAutoReceiveDefaultValue,
              )
              as bool)) {
        final Map<dynamic, dynamic> params =
            event['params'] as Map<dynamic, dynamic>;
        final List<dynamic> results = params['result'] as List<dynamic>;
        for (int i = 0; i < results.length; i += 1) {
          final Map<dynamic, dynamic> tx = results[i] as Map<dynamic, dynamic>;
          if (tx.containsKey('toAddress') &&
              kDefaultAddressList.contains(tx['toAddress'])) {
            final Hash hash = Hash.parse(tx['hash'] as String);
            unawaited(sl<AutoReceiveTxWorker>().addHash(hash));
          }
        }

        final Map<dynamic, dynamic> result =
            results.first as Map<dynamic, dynamic>;
        final Object? height = result['height'];
        if (!result.containsKey('blockType') &&
            height is int &&
            (_kHeight == 0 || height >= _kHeight + 1)) {
          _kHeight = height;
          if (sl<AutoReceiveTxWorker>().pool.isNotEmpty &&
              kWalletFile != null) {
            unawaited(sl<AutoReceiveTxWorker>().autoReceive());
          }
        }
      }
    });
  }

  static Future<void> _getSubscriptionForMomentums() =>
      zenon!.subscribe.toMomentums();

  static Future<void> _getSubscriptionForAllAccountEvents() =>
      zenon!.subscribe.toAllAccountBlocks();

  /// Loads persisted user node URLs from Hive into [kDbNodes].
  static Future<void> loadDbNodes({PlatformCapabilities? capabilities}) async {
    final PlatformCapabilities caps = capabilities ?? platformCapabilities;
    if (!Hive.isBoxOpen(kNodesBox)) {
      await Hive.openBox<String>(kNodesBox);
    }
    final Box<String> nodesBox = Hive.box<String>(kNodesBox);
    if (kDbNodes.isNotEmpty) {
      kDbNodes.clear();
    }
    kDbNodes.addAll(
      caps.supportsEmbeddedNode
          ? nodesBox.values
          : nodesBox.values.where((String node) => node != kEmbeddedNode),
    );
    // Handle the case in which some default nodes were deleted
    // so they can't be found in the cache
    final String? currentNode = kCurrentNode;
    if (currentNode != null &&
        currentNode.isNotEmpty &&
        (caps.supportsEmbeddedNode ||
            (currentNode != kEmbeddedNode &&
                currentNode != kLocalhostDefaultNodeUrl)) &&
        !kDefaultNodes.contains(currentNode) &&
        !kDefaultCommunityNodes.contains(currentNode) &&
        !kDefaultPublicCommunityNodes.contains(currentNode) &&
        !kDbNodes.contains(currentNode)) {
      kDefaultNodes.add(currentNode);
    }
  }

  /// Ensures a node is configured (defaulting to [kEmbeddedNode] on desktop
  /// or a shuffled `wss://` community node on mobile) and starts the embedded
  /// node if selected on desktop and not yet running.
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
    if (!caps.supportsEmbeddedNode) {
      if (selectedNode == null || selectedNode == kEmbeddedNode) {
        selectedNode = resolveDefaultNode(capabilities: caps);
      }
      kCurrentNode = selectedNode;
      if (selectedNode != null &&
          (persistedNode == null ||
              persistedNode.isEmpty ||
              persistedNode == kEmbeddedNode)) {
        try {
          await sharedPrefsService?.put(kSelectedNodeKey, selectedNode);
        } on Object catch (_) {}
      }
      return;
    }

    selectedNode ??= kEmbeddedNode;
    kCurrentNode = selectedNode;
    if (persistedNode == null || persistedNode.isEmpty) {
      try {
        await sharedPrefsService?.put(kSelectedNodeKey, selectedNode);
      } on Object catch (_) {}
    }

    if (selectedNode == kEmbeddedNode && !kEmbeddedNodeRunning) {
      await (startNode ?? setNode)();
    }
  }

  /// Restores the saved node selection into [kCurrentNode] and starts the
  /// embedded full node when selected and not already reachable on desktop.
  ///
  /// On mobile platforms, embedded node selection is rejected and first-run
  /// startup defaults to a shuffled `wss://` community node without enabling
  /// permanent wake locks.
  static Future<void> setNode({
    PlatformCapabilities? capabilities,
    List<String>? communityNodes,
    Random? random,
  }) async {
    final PlatformCapabilities caps = capabilities ?? platformCapabilities;
    final String? savedNode = sharedPrefsService!.get(kSelectedNodeKey);

    if (!caps.supportsEmbeddedNode) {
      if (savedNode == null ||
          savedNode.isEmpty ||
          savedNode == kEmbeddedNode) {
        final String? mobileDefault = resolveDefaultNode(
          capabilities: caps,
          communityNodes: communityNodes,
          random: random,
        );
        kCurrentNode = mobileDefault;
        if (mobileDefault != null) {
          await sharedPrefsService!.put(kSelectedNodeKey, mobileDefault);
        }
      } else {
        kCurrentNode = savedNode;
      }
      return;
    }

    kCurrentNode = savedNode;

    if (savedNode == kEmbeddedNode && !kEmbeddedNodeRunning) {
      // First we need to check if the node is not already running
      final bool isConnectionEstablished =
          await NodeUtils.establishConnectionToNode(kLocalhostDefaultNodeUrl);
      if (!isConnectionEstablished) {
        // Acquire WakeLock
        if (!await WakelockPlus.enabled) {
          unawaited(WakelockPlus.enable());
        }
        // Initialize local full node
        await Isolate.spawn(
          EmbeddedNode.runNode,
          <String>[''],
          onExit: sl<ReceivePort>(instanceName: 'embeddedStoppedPort').sendPort,
        );

        kEmbeddedNodeRunning = true;
      }
    }
  }
}
