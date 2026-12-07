import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:hive_ce/hive_ce.dart';
import 'package:logging/logging.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:zenon_syrius_wallet_flutter/embedded_node/embedded_node.dart';
import 'package:zenon_syrius_wallet_flutter/embedded_node/embedded_node_storage.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/model/model.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/auto_receive_tx/auto_receive_tx.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/notifications/notifications.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/p2p_swaps/data/htlc_swap_repository.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/p2p_swaps/services/htlc_swap_sync_service.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/exceptions/exceptions.dart';
import 'package:zenon_syrius_wallet_flutter/services/i_web3wallet_service.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Persistence and connection operations for Node Management views.
abstract interface class NodeManagementRepository {
  /// Shuffles the default community nodes list for balanced load distribution.
  void shuffleCommunityNodes();

  /// Returns all available nodes (default, community, and user-added).
  List<String> getAvailableNodes();

  /// Returns whether [node] is a built-in default node.
  bool isDefaultNode(String node);

  /// Returns whether [node] is a community node.
  bool isCommunityNode(String node);

  /// Returns the currently active node, or [fallback] if none is configured.
  String getCurrentNode({required String fallback});

  /// Returns the configured client chain identifier.
  int getClientChainId();

  /// Fetches the connected node's chain identifier, or returns `null` if the
  /// RPC lookup fails instead of fabricating a fallback chain ID.
  Future<int?> getNodeChainId();

  /// Fetches the frontier momentum's chain identifier from the connected node.
  Future<int> getFrontierChainId();

  /// Returns `true` when the live WebSocket client is currently open.
  bool isWebSocketConnected();

  /// Returns `true` when the live WebSocket client is currently open and
  /// connected to [node].
  bool isConnectedToNode(String node);

  /// Probes [node]'s frontier momentum chain identifier over an independent
  /// connection without mutating the active live WebSocket client.
  ///
  /// Implementations that cannot probe independently (for example, a stopped
  /// embedded node or a test fake exercising live connect) return
  /// [NodeChainProbeResult.unsupported].
  Future<NodeChainProbeResult> probeNodeChainId(String node);

  /// Establishes a WebSocket connection to [node] (starting the embedded node
  /// when required).
  ///
  /// When [node] is [kEmbeddedNode]:
  /// - [requireBundledLaunch] enforces a fresh Syrius-owned bundled embedded
  ///   node launch and refuses to reuse an external localhost listener.
  /// - [allowChainMismatchReuse] permits reusing an already-running standalone
  ///   localhost node on a different chain ID only after the user explicitly
  ///   confirmed a mismatch prompt.
  /// - When [approvedMismatchChainId] is provided alongside
  ///   [allowChainMismatchReuse], only a standalone node reporting that exact
  ///   approved chain ID (or matching the configured client chain ID) is
  ///   accepted; any other mismatched chain ID throws without persisting
  ///   consent.
  Future<bool> connectToNode(
    String node, {
    bool requireBundledLaunch = false,
    bool allowChainMismatchReuse = false,
    int? approvedMismatchChainId,
  });

  /// Closes the active WebSocket connection and invalidates its session so
  /// stale RPC clients or timers are not used.
  void disconnectFromNode();

  /// Stops the embedded full node if it is currently running.
  Future<void> stopEmbeddedNode();

  /// Waits for any pending embedded node isolate exit before probing or
  /// starting the embedded node.
  ///
  /// Returns `true` when no embedded node stop is pending or the isolate
  /// exited before the wait timeout, and `false` if the previous isolate is
  /// still stopping.
  Future<bool> waitForPendingEmbeddedStop();

  /// Returns whether the embedded full node isolate is currently running.
  bool? isEmbeddedNodeRunning();

  /// Inspects per-chain embedded node storage path, saved configuration,
  /// auto-detected `genesis.json`, and pre-launch validation state for
  /// [chainId].
  EmbeddedNodeChainStatus? getEmbeddedNodeChainStatus(int chainId);

  /// Validates and persists per-chain embedded node [config] for [chainId].
  Future<void> saveEmbeddedNodeChainConfig({
    required int chainId,
    required EmbeddedNodeChainConfig config,
  });

  /// Persists explicit user approval to modify the currently detected
  /// standalone `znnd` `<defaultDataDir>/config.json` ONLY when its on-disk
  /// fingerprint still matches [expectedFingerprint].
  ///
  /// Returns `true` when approval succeeded for [expectedFingerprint], or
  /// `false` if the on-disk configuration changed before approval was
  /// persisted.
  Future<bool> approveEmbeddedExternalConfig({
    required String expectedFingerprint,
  });

  /// Deletes ONLY the strict allowlist of `go-zenon` sync artifacts inside
  /// the data directory for [chainId], preserving wallet files, app cache,
  /// `config.json`, `genesis.json`, and sibling chain directories.
  ///
  /// Closes the active WebSocket client first only when
  /// [disconnectActiveWebSocket] is `true` (confirmed node is
  /// [kEmbeddedNode]), so a standalone localhost connection is never severed
  /// by URL matching during a wipe-only operation.
  Future<void> wipeEmbeddedNodeChainData({
    required int chainId,
    required bool disconnectActiveWebSocket,
  });

  /// Persists [node] as the selected node and atomically updates [kCurrentNode]
  /// and [kNodeChainId] (using [verifiedChainId], or clearing [kNodeChainId] to
  /// `null` when unverified so a previous node's chain ID is never carried
  /// over).
  Future<void> saveSelectedNode(String node, {int? verifiedChainId});

  /// Stops [HtlcSwapSyncService] and awaits any in-flight HTLC block scan,
  /// returning whether the service was running before stopping.
  Future<bool> stopHtlcSwapSync();

  /// Starts [HtlcSwapSyncService] if registered.
  void startHtlcSwapSync();

  /// Returns the persisted monotonic embedded-node wipe generation for
  /// [chainId], or `0` if absent.
  int getHtlcWipeGeneration(int chainId);

  /// Increments and persists the monotonic embedded-node wipe generation for
  /// [chainId] before deleting chain sync data.
  Future<int> incrementHtlcWipeGeneration({required int chainId});

  /// Returns whether the active wallet's applied HTLC wipe generation for
  /// [chainId] lags behind the persisted global wipe generation.
  Future<bool> isHtlcCheckpointResetPending({required int chainId});

  /// Resets the last checked HTLC swap block height for [chainId] to `0`,
  /// optionally recording [wipeGeneration] atomically in the active wallet's
  /// checkpoint row.
  Future<void> resetLastCheckedHtlcBlockHeight({
    required int chainId,
    int? wipeGeneration,
  });

  /// Adds a custom [node] URL to Hive storage and reloads cached DB nodes.
  Future<void> addCustomNode(String node);

  /// Replaces [oldNode] with [newNode] in Hive storage and reloads DB nodes.
  Future<void> updateCustomNode({
    required String oldNode,
    required String newNode,
  });

  /// Deletes custom [node] from Hive storage and updates cached DB nodes.
  Future<void> deleteCustomNode(String node);

  /// Persists [chainId] and updates the SDK chain identifier.
  Future<void> saveClientChainId(int chainId);

  /// Notifies WalletConnect sessions about the updated client [chainId].
  Future<void> notifyClientChainIdChanged(int chainId);

  /// Returns whether auto-receive is currently enabled.
  bool getAutoReceive();

  /// Persists the auto-receive preference.
  Future<void> saveAutoReceive({required bool enabled});

  /// Fetches unreceived transactions and triggers the auto-receive worker.
  Future<void> triggerAutoReceive();

  /// Clears any pending auto-receive transaction hashes.
  void clearAutoReceivePool();

  /// Records a wallet notification.
  Future<void> addNotification(WalletNotification notification);

  /// Records an error notification.
  Future<void> reportError(Object error, String title);
}

/// Default Hive/SDK implementation of [NodeManagementRepository].
final class DefaultNodeManagementRepository
    implements NodeManagementRepository {
  /// Creates a [DefaultNodeManagementRepository].
  DefaultNodeManagementRepository({
    this._prefsService,
    this._capabilities,
    @visibleForTesting this._embeddedRootDir,
    @visibleForTesting this._probeNodeChainIdentifier,
    @visibleForTesting this._spawnEmbeddedNode,
    @visibleForTesting this._establishConnection,
    @visibleForTesting this._closeEmbeddedNode,
    @visibleForTesting this._isWakelockEnabled,
    @visibleForTesting this._enableWakelock,
    @visibleForTesting this._embeddedConnectionDelay,
    @visibleForTesting this._embeddedConnectTimeout,
    @visibleForTesting this._embeddedConnectPollInterval,
    @visibleForTesting this._embeddedStopWaitTimeout,
  });

  final SharedPrefsService? _prefsService;
  final PlatformCapabilities? _capabilities;
  final Directory? _embeddedRootDir;
  final Future<NodeChainProbeResult> Function(String url)?
  _probeNodeChainIdentifier;
  final Future<void> Function()? _spawnEmbeddedNode;
  final Future<bool> Function(String url)? _establishConnection;
  final Future<void> Function()? _closeEmbeddedNode;
  final Future<bool> Function()? _isWakelockEnabled;
  final Future<void> Function()? _enableWakelock;
  final Duration? _embeddedConnectionDelay;
  final Duration? _embeddedConnectTimeout;
  final Duration? _embeddedConnectPollInterval;
  final Duration? _embeddedStopWaitTimeout;

  PlatformCapabilities get _caps => _capabilities ?? platformCapabilities;

  SharedPrefsService get _prefs => _prefsService ?? sharedPrefsService!;

  Iterable<String> _effectiveCommunityNodes() {
    final List<String> merged = NodeUtils.mergeDefaultCommunityNodes(
      kDefaultCommunityNodes,
    );
    if (_caps.supportsEmbeddedNode) {
      return merged;
    }
    return merged.where(
      (String node) =>
          node != kEmbeddedNode && node != kLocalhostDefaultNodeUrl,
    );
  }

  @override
  void shuffleCommunityNodes() {
    if (kDefaultCommunityNodes.isEmpty) {
      kDefaultCommunityNodes = List<String>.of(kDefaultPublicCommunityNodes);
    }
    kDefaultCommunityNodes.shuffle();
  }

  @override
  List<String> getAvailableNodes() {
    final Iterable<String> defaults = NodeUtils.defaultNodesForPlatform(
      capabilities: _caps,
    );
    final Iterable<String> customNodes = _caps.supportsEmbeddedNode
        ? kDbNodes
        : kDbNodes.where(
            (String node) =>
                node != kEmbeddedNode && node != kLocalhostDefaultNodeUrl,
          );
    return <String>{
      ...defaults,
      ..._effectiveCommunityNodes(),
      ...customNodes,
    }.toList(growable: false);
  }

  @override
  bool isDefaultNode(String node) =>
      NodeUtils.defaultNodesForPlatform(capabilities: _caps).contains(node);

  @override
  bool isCommunityNode(String node) =>
      kDefaultCommunityNodes.contains(node) ||
      kDefaultPublicCommunityNodes.contains(node);

  @override
  String getCurrentNode({required String fallback}) {
    if (!_caps.supportsEmbeddedNode) {
      if (kCurrentNode != null &&
          kCurrentNode!.isNotEmpty &&
          kCurrentNode != kEmbeddedNode) {
        return kCurrentNode!;
      }
      final String? resolved = NodeUtils.resolveDefaultNode(
        capabilities: _caps,
      );
      if (resolved != null) {
        return resolved;
      }
      if (fallback != kEmbeddedNode && fallback.isNotEmpty) {
        return fallback;
      }
      final List<String> available = getAvailableNodes();
      return available.isNotEmpty ? available.first : '';
    }
    return kCurrentNode ?? fallback;
  }

  @override
  int getClientChainId() {
    final SharedPrefsService? prefs = _prefsService ?? sharedPrefsService;
    if (prefs == null) {
      return getChainIdentifier();
    }
    return prefs.get(kChainIdKey, defaultValue: kChainIdDefaultValue) as int;
  }

  @override
  Future<int?> getNodeChainId() => NodeUtils.tryGetNodeChainIdentifier();

  @override
  Future<int> getFrontierChainId() async {
    final Momentum momentum = await zenon!.ledger.getFrontierMomentum();
    return momentum.chainIdentifier;
  }

  @override
  bool isWebSocketConnected() {
    final Zenon? client = zenon;
    if (client == null) {
      return false;
    }
    try {
      return client.wsClient.status() == WebsocketStatus.running &&
          !client.wsClient.isClosed();
    } on Object {
      return false;
    }
  }

  @override
  bool isConnectedToNode(String node) =>
      NodeUtils.isWebSocketConnectedToNode(node);

  @override
  Future<NodeChainProbeResult> probeNodeChainId(String node) async {
    if (!_caps.supportsEmbeddedNode && node == kEmbeddedNode) {
      throw LocalizedSyriusException(
        SyriusErrorCode.embeddedNodeNotSupportedOnMobile,
      );
    }
    if (node == kEmbeddedNode &&
        (NodeUtils.isEmbeddedNodeStopPending ||
            (kEmbeddedNodeRunning &&
                kEmbeddedNodeChainId != getClientChainId()))) {
      return const NodeChainProbeResult.unsupported();
    }
    final String targetUrl = NodeUtils.resolveWebSocketUrl(node);
    final NodeChainProbeResult result =
        await (_probeNodeChainIdentifier ?? NodeUtils.probeNodeChainIdentifier)(
          targetUrl,
        );
    if (node == kEmbeddedNode && !result.reachable) {
      return const NodeChainProbeResult.unsupported();
    }
    return result;
  }

  Future<void> _defaultSpawnEmbeddedNode() async {
    final String manifestJson = await EmbeddedNode.loadBundledManifestJson();
    await Isolate.spawn(
      EmbeddedNode.runNode,
      <String>[manifestJson],
      onExit: sl<ReceivePort>(instanceName: 'embeddedStoppedPort').sendPort,
      debugName: 'EmbeddedNodeIsolate',
    );
  }

  Future<bool> _spawnAndConnectEmbeddedNode({
    required String targetUrl,
    required int targetChainId,
    required Future<bool> Function(String url) establish,
  }) async {
    try {
      final bool wakelockOn =
          await (_isWakelockEnabled ?? () => WakelockPlus.enabled)();
      if (!wakelockOn) {
        await (_enableWakelock ?? WakelockPlus.enable)();
      }
    } on Object catch (error, stackTrace) {
      Logger('DefaultNodeManagementRepository').log(
        Level.WARNING,
        'connectToNode: wakelock enable failed',
        error,
        stackTrace,
      );
    }

    bool spawnedByThisAttempt = false;
    bool isConnectionEstablished = false;
    try {
      await NodeUtils.clearAcceptedStandaloneLocalhostChainId(
        prefs: _prefsService ?? sharedPrefsService,
      );
      await (_spawnEmbeddedNode ?? _defaultSpawnEmbeddedNode)();
      spawnedByThisAttempt = true;
      kEmbeddedNodeRunning = true;
      kEmbeddedNodeChainId = targetChainId;

      if (_embeddedConnectionDelay != null && _embeddedConnectTimeout == null) {
        await Future<void>.delayed(_embeddedConnectionDelay);
        isConnectionEstablished = await establish(targetUrl);
      } else {
        final Duration timeout =
            _embeddedConnectTimeout ?? kEmbeddedConnectionDelay;
        final Duration pollInterval =
            _embeddedConnectPollInterval ?? const Duration(milliseconds: 500);
        final Stopwatch stopwatch = Stopwatch()..start();
        while (!isConnectionEstablished) {
          final Duration remaining = timeout - stopwatch.elapsed;
          if (remaining <= Duration.zero) {
            break;
          }
          final Duration step = remaining < pollInterval
              ? remaining
              : pollInterval;
          await Future<void>.delayed(step);
          isConnectionEstablished = await establish(targetUrl);
        }
      }
      return isConnectionEstablished;
    } finally {
      if (spawnedByThisAttempt && !isConnectionEstablished) {
        try {
          await stopEmbeddedNode();
        } on Object catch (closeError, closeStackTrace) {
          Logger('DefaultNodeManagementRepository').log(
            Level.WARNING,
            'connectToNode: failed to stop tentatively started '
            'embedded node',
            closeError,
            closeStackTrace,
          );
        }
      }
    }
  }

  @override
  Future<bool> connectToNode(
    String node, {
    bool requireBundledLaunch = false,
    bool allowChainMismatchReuse = false,
    int? approvedMismatchChainId,
  }) async {
    if (!_caps.supportsEmbeddedNode && node == kEmbeddedNode) {
      throw LocalizedSyriusException(
        SyriusErrorCode.embeddedNodeNotSupportedOnMobile,
      );
    }
    if (node != kEmbeddedNode &&
        !InputValidators.isValidNodeUrl(
          node,
          allowLoopbackWs: _caps.supportsEmbeddedNode,
        )) {
      throw ArgumentError.value(
        node,
        'node',
        'Remote nodes must use encrypted wss:// with a valid host and port',
      );
    }

    final String targetUrl = NodeUtils.resolveWebSocketUrl(node);
    final Future<bool> Function(String url) establish =
        _establishConnection ?? NodeUtils.establishConnectionToNode;

    if (node == kEmbeddedNode) {
      final bool previousStopFinished = await waitForPendingEmbeddedStop();
      if (!previousStopFinished) {
        return false;
      }

      final int targetChainId = getClientChainId();
      final bool runningForSameChain =
          kEmbeddedNodeRunning && kEmbeddedNodeChainId == targetChainId;
      final bool runningForDifferentChain =
          kEmbeddedNodeRunning && kEmbeddedNodeChainId != targetChainId;
      final Future<NodeChainProbeResult> Function(String url) probeLocalhost =
          _probeNodeChainIdentifier ?? NodeUtils.probeNodeChainIdentifier;

      if (requireBundledLaunch) {
        await NodeUtils.resetWebSocketSession();
        if (kEmbeddedNodeRunning) {
          await stopEmbeddedNode();
          if (NodeUtils.isEmbeddedNodeStopPending || kEmbeddedNodeRunning) {
            return false;
          }
        }

        final NodeChainProbeResult localhostProbe = await probeLocalhost(
          targetUrl,
        );
        if (localhostProbe.reachable ||
            localhostProbe.portOccupied ||
            !localhostProbe.supported) {
          throw LocalizedSyriusException(
            SyriusErrorCode.embeddedNodePortInUse,
            arguments: <String, Object>{'url': targetUrl},
          );
        }

        await EmbeddedNodeStorage.prepareConfigForChain(
          targetChainId,
          prefs: _prefsService ?? sharedPrefsService,
          rootDir: _embeddedRootDir,
        );

        return await _spawnAndConnectEmbeddedNode(
          targetUrl: targetUrl,
          targetChainId: targetChainId,
          establish: establish,
        );
      }

      if (runningForSameChain) {
        await NodeUtils.resetWebSocketSession();
        return await establish(targetUrl);
      }

      if (runningForDifferentChain) {
        await EmbeddedNodeStorage.prepareConfigForChain(
          targetChainId,
          prefs: _prefsService ?? sharedPrefsService,
          rootDir: _embeddedRootDir,
        );
        await NodeUtils.resetWebSocketSession();
        await stopEmbeddedNode();
        if (NodeUtils.isEmbeddedNodeStopPending || kEmbeddedNodeRunning) {
          return false;
        }
        final NodeChainProbeResult localhostProbe = await probeLocalhost(
          targetUrl,
        );
        if (localhostProbe.reachable ||
            localhostProbe.portOccupied ||
            !localhostProbe.supported) {
          throw LocalizedSyriusException(
            SyriusErrorCode.embeddedNodePortInUse,
            arguments: <String, Object>{'url': targetUrl},
          );
        }
        return await _spawnAndConnectEmbeddedNode(
          targetUrl: targetUrl,
          targetChainId: targetChainId,
          establish: establish,
        );
      }

      // No bundled embedded isolate is currently running: probe localhost first
      // so a usable standalone node can be reused without requiring local
      // genesis files or mutating config.json.
      final NodeChainProbeResult localhostProbe = await probeLocalhost(
        targetUrl,
      );
      if (localhostProbe.supported &&
          localhostProbe.reachable &&
          localhostProbe.chainId != null) {
        final int probedChainId = localhostProbe.chainId!;
        if (approvedMismatchChainId != null &&
            probedChainId != targetChainId &&
            probedChainId != approvedMismatchChainId) {
          throw LocalizedSyriusException(
            SyriusErrorCode.embeddedNodeChainIdMismatch,
            arguments: <String, Object>{
              'actualChainId': probedChainId,
              'expectedChainId': targetChainId,
            },
          );
        }
        final bool previouslyAccepted =
            NodeUtils.isStandaloneLocalhostChainAccepted(
              probedChainId,
              endpoint: targetUrl,
              clientChainId: targetChainId,
              prefs: _prefsService ?? sharedPrefsService,
            );
        if (probedChainId == targetChainId ||
            allowChainMismatchReuse ||
            previouslyAccepted) {
          if (allowChainMismatchReuse &&
              probedChainId != targetChainId &&
              (approvedMismatchChainId == null ||
                  probedChainId == approvedMismatchChainId)) {
            await NodeUtils.setAcceptedStandaloneLocalhostChainId(
              probedChainId,
              endpoint: targetUrl,
              clientChainId: targetChainId,
              prefs: _prefsService ?? sharedPrefsService,
            );
          }
          await NodeUtils.resetWebSocketSession();
          return await establish(targetUrl);
        }
        throw LocalizedSyriusException(
          SyriusErrorCode.embeddedNodeChainIdMismatch,
          arguments: <String, Object>{
            'actualChainId': probedChainId,
            'expectedChainId': targetChainId,
          },
        );
      }
      if (localhostProbe.portOccupied || !localhostProbe.supported) {
        throw LocalizedSyriusException(
          SyriusErrorCode.embeddedNodePortInUse,
          arguments: <String, Object>{'url': targetUrl},
        );
      }

      await EmbeddedNodeStorage.prepareConfigForChain(
        targetChainId,
        prefs: _prefsService ?? sharedPrefsService,
        rootDir: _embeddedRootDir,
      );
      await NodeUtils.resetWebSocketSession();
      return await _spawnAndConnectEmbeddedNode(
        targetUrl: targetUrl,
        targetChainId: targetChainId,
        establish: establish,
      );
    }

    await NodeUtils.resetWebSocketSession();
    return await establish(targetUrl);
  }

  @override
  void disconnectFromNode() {
    unawaited(NodeUtils.resetWebSocketSession());
  }

  @override
  Future<void> stopEmbeddedNode() =>
      (_closeEmbeddedNode ??
      () => NodeUtils.closeEmbeddedNode(capabilities: _caps))();

  @override
  bool isEmbeddedNodeRunning() => kEmbeddedNodeRunning;

  @override
  EmbeddedNodeChainStatus getEmbeddedNodeChainStatus(int chainId) =>
      EmbeddedNodeStorage.inspectChainStatus(
        chainId,
        prefs: _prefsService ?? sharedPrefsService,
        rootDir: _embeddedRootDir,
      );

  @override
  Future<void> saveEmbeddedNodeChainConfig({
    required int chainId,
    required EmbeddedNodeChainConfig config,
  }) async {
    await EmbeddedNodeStorage.saveChainConfig(
      chainId,
      config,
      prefs: _prefs,
      rootDir: _embeddedRootDir,
    );
  }

  @override
  Future<bool> approveEmbeddedExternalConfig({
    required String expectedFingerprint,
  }) async {
    final EmbeddedNodeExternalConfigInfo current =
        EmbeddedNodeStorage.inspectExternalConfig(
          prefs: _prefsService ?? sharedPrefsService,
          rootDir: _embeddedRootDir,
        );
    if (current.fingerprint != expectedFingerprint) {
      return false;
    }
    final EmbeddedNodeExternalConfigInfo updated =
        await EmbeddedNodeStorage.approveExternalConfigModification(
          expectedFingerprint: expectedFingerprint,
          prefs: _prefs,
          rootDir: _embeddedRootDir,
        );
    return !updated.requiresConfirmationBeforeRewrite &&
        updated.fingerprint == expectedFingerprint;
  }

  @override
  Future<void> wipeEmbeddedNodeChainData({
    required int chainId,
    required bool disconnectActiveWebSocket,
  }) async {
    if (!_caps.supportsEmbeddedNode) {
      throw LocalizedSyriusException(
        SyriusErrorCode.embeddedNodeNotSupportedOnMobile,
      );
    }
    if (disconnectActiveWebSocket) {
      await NodeUtils.resetWebSocketSession();
    }
    if (NodeUtils.isEmbeddedNodeStopPending) {
      final bool previousStopFinished = await waitForPendingEmbeddedStop();
      if (!previousStopFinished) {
        throw LocalizedSyriusException(
          SyriusErrorCode.embeddedNodeStillStopping,
        );
      }
    } else if (kEmbeddedNodeRunning) {
      await stopEmbeddedNode();
    }
    if (NodeUtils.isEmbeddedNodeStopPending || kEmbeddedNodeRunning) {
      throw LocalizedSyriusException(SyriusErrorCode.embeddedNodeStillStopping);
    }
    await EmbeddedNodeStorage.wipeChainData(chainId, rootDir: _embeddedRootDir);
  }

  @override
  Future<bool> waitForPendingEmbeddedStop() => _embeddedStopWaitTimeout != null
      ? NodeUtils.waitForPendingEmbeddedNodeStop(
          timeout: _embeddedStopWaitTimeout,
        )
      : NodeUtils.waitForPendingEmbeddedNodeStop();

  @override
  Future<void> saveSelectedNode(String node, {int? verifiedChainId}) async {
    if (NodeUtils.resolveWebSocketUrl(node) != kLocalhostDefaultNodeUrl) {
      await NodeUtils.clearAcceptedStandaloneLocalhostChainId(
        prefs: _prefsService ?? sharedPrefsService,
      );
    }
    await _prefs.put(kSelectedNodeKey, node);
    NodeUtils.setCurrentNodeAndChainId(
      node,
      connectedNodeChainId: verifiedChainId,
    );
    if (NodeUtils.isWebSocketConnectedToCurrentNode()) {
      await NodeUtils.resetWebSocketSession(stopClient: false);
      await NodeUtils.reuseConnectedWebSocketForActiveWallet();
    }
  }

  @override
  Future<bool> stopHtlcSwapSync() async {
    if (!sl.isRegistered<HtlcSwapSyncService>()) {
      return false;
    }
    final HtlcSwapSyncService service = sl<HtlcSwapSyncService>();
    final bool wasRunning = service.isRunning;
    await service.stop();
    return wasRunning;
  }

  @override
  void startHtlcSwapSync() {
    if (sl.isRegistered<HtlcSwapSyncService>()) {
      sl<HtlcSwapSyncService>().start();
    }
  }

  @override
  int getHtlcWipeGeneration(int chainId) =>
      EmbeddedNodeStorage.getChainWipeGeneration(
        chainId,
        prefs: _prefsService ?? sharedPrefsService,
      );

  @override
  Future<int> incrementHtlcWipeGeneration({required int chainId}) =>
      EmbeddedNodeStorage.incrementChainWipeGeneration(chainId, prefs: _prefs);

  @override
  Future<bool> isHtlcCheckpointResetPending({required int chainId}) async {
    final int requiredGeneration = getHtlcWipeGeneration(chainId);
    if (requiredGeneration <= 0) {
      return false;
    }
    if (!sl.isRegistered<HtlcSwapRepository>()) {
      return true;
    }
    final int appliedGeneration = await sl<HtlcSwapRepository>()
        .getLastAppliedHtlcWipeGeneration(chainId: chainId);
    return appliedGeneration < requiredGeneration;
  }

  @override
  Future<void> resetLastCheckedHtlcBlockHeight({
    required int chainId,
    int? wipeGeneration,
  }) async {
    if (wipeGeneration != null) {
      await sl<HtlcSwapRepository>()
          .resetLastCheckedHtlcBlockHeightForGeneration(
            chainId: chainId,
            wipeGeneration: wipeGeneration,
          );
      return;
    }
    await sl<HtlcSwapRepository>().storeLastCheckedHtlcBlockHeight(
      0,
      chainId: chainId,
    );
  }

  @override
  Future<void> addCustomNode(String node) async {
    if (!InputValidators.isValidNodeUrl(
      node,
      allowLoopbackWs: _caps.supportsEmbeddedNode,
    )) {
      throw ArgumentError.value(
        node,
        'node',
        'Remote nodes must use encrypted wss:// with a valid host and port',
      );
    }
    if (!Hive.isBoxOpen(kNodesBox)) {
      await Hive.openBox<String>(kNodesBox);
    }
    await Hive.box<String>(kNodesBox).add(node);
    await NodeUtils.loadDbNodes();
  }

  @override
  Future<void> updateCustomNode({
    required String oldNode,
    required String newNode,
  }) async {
    if (!InputValidators.isValidNodeUrl(
      newNode,
      allowLoopbackWs: _caps.supportsEmbeddedNode,
    )) {
      throw ArgumentError.value(
        newNode,
        'newNode',
        'Remote nodes must use encrypted wss:// with a valid host and port',
      );
    }
    if (!Hive.isBoxOpen(kNodesBox)) {
      await Hive.openBox<String>(kNodesBox);
    }
    final Box<String> nodesBox = Hive.box<String>(kNodesBox);
    final dynamic nodeKey = nodesBox.keys.firstWhere(
      (dynamic key) => nodesBox.get(key) == oldNode,
    );
    await nodesBox.put(nodeKey, newNode);
    await NodeUtils.loadDbNodes();
  }

  @override
  Future<void> deleteCustomNode(String node) async {
    if (!Hive.isBoxOpen(kNodesBox)) {
      await Hive.openBox<String>(kNodesBox);
    }
    final Box<String> nodesBox = Hive.box<String>(kNodesBox);
    final dynamic nodeKey = nodesBox.keys.firstWhere(
      (dynamic key) => nodesBox.get(key) == node,
    );
    await nodesBox.delete(nodeKey);
    kDbNodes.remove(node);
  }

  @override
  Future<void> saveClientChainId(int chainId) async {
    await _prefs.put(kChainIdKey, chainId);
    setChainIdentifier(chainIdentifier: chainId);
    NodeUtils.notifyNodeStateChanged();
  }

  @override
  Future<void> notifyClientChainIdChanged(int chainId) async {
    await sl<IWeb3WalletService>().emitChainIdChangeEvent(chainId.toString());
  }

  @override
  bool getAutoReceive() =>
      _prefs.get(kAutoReceiveKey, defaultValue: kAutoReceiveDefaultValue)
          as bool;

  @override
  Future<void> saveAutoReceive({required bool enabled}) async {
    await _prefs.put(kAutoReceiveKey, enabled);
  }

  @override
  Future<void> triggerAutoReceive() async {
    try {
      await NodeUtils.getUnreceivedTransactions();
      await sl<AutoReceiveTxWorker>().autoReceive();
    } on Object catch (error, stackTrace) {
      Logger(
        'DefaultNodeManagementRepository',
      ).log(Level.WARNING, 'triggerAutoReceive', error, stackTrace);
    }
  }

  @override
  void clearAutoReceivePool() {
    final AutoReceiveTxWorker worker = sl<AutoReceiveTxWorker>();
    if (worker.pool.isNotEmpty) {
      worker.clearPool();
    }
  }

  @override
  Future<void> addNotification(WalletNotification notification) =>
      sl.get<NotificationsBloc>().addNotification(notification);

  @override
  Future<void> reportError(Object error, String title) =>
      NotificationUtils.sendNotificationError(error, title);
}
