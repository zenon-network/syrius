import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:logging/logging.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/functions.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/input_validators.dart';
import 'package:zenon_syrius_wallet_flutter/utils/node_utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Resolves, persists, and connects to a shuffled mobile default `wss://`
/// community node so mobile onboarding skips the manual node picker screen.
abstract interface class MobileAutoNodeConnector {
  /// Ensures a valid non-embedded mobile node is selected into [kCurrentNode]
  /// and persisted under [kSelectedNodeKey].
  ///
  /// Returns the selected node URL, or `null` if no community nodes are
  /// available.
  Future<String?> ensureDefaultNodeSelected();

  /// Triggers a non-blocking WebSocket connection to the active node if it is
  /// not already connected or connecting, failing over sequentially across the
  /// remaining shuffled `wss://` community candidates if the selected node is
  /// unreachable.
  Future<void> connectInBackground();
}

/// Default [MobileAutoNodeConnector] delegating to [NodeUtils] and
/// `assets/community-nodes.json` per `docs/mobile/syrius-mobile-spec.md` §3.2.
final class DefaultMobileAutoNodeConnector implements MobileAutoNodeConnector {
  /// Creates a [DefaultMobileAutoNodeConnector].
  DefaultMobileAutoNodeConnector({
    // Retained for caller consistency across platform-aware onboarding wiring;
    // mobile auto-node selection always excludes embedded/localhost nodes.
    // ignore: avoid_unused_constructor_parameters
    PlatformCapabilities? capabilities,
    SharedPrefsService? Function()? prefsProvider,
    this._communityNodes,
    this._random,
    Future<List<String>> Function()? loadCommunityNodesFromAssets,
    Future<bool> Function(String url)? establishConnection,
    Future<void> Function()? reconnectWebSocket,
    this._connectionTimeout = defaultConnectionTimeout,
  }) : _prefsProvider = prefsProvider ?? _defaultPrefsProvider,
       _hasCustomAssetLoader = loadCommunityNodesFromAssets != null,
       _loadCommunityNodesFromAssets =
           loadCommunityNodesFromAssets ?? _defaultLoadCommunityNodesFromAssets,
       _hasCustomEstablishConnection = establishConnection != null,
       _establishConnection =
           establishConnection ?? _defaultEstablishConnection,
       _hasCustomReconnectWebSocket = reconnectWebSocket != null,
       _reconnectWebSocket =
           reconnectWebSocket ?? NodeUtils.reconnectWebSocketIfNeeded;

  /// Default timeout applied to each candidate connection attempt during
  /// background failover.
  static const Duration defaultConnectionTimeout = Duration(seconds: 6);

  final SharedPrefsService? Function() _prefsProvider;
  final List<String>? _communityNodes;
  final Random? _random;
  final bool _hasCustomAssetLoader;
  final Future<List<String>> Function() _loadCommunityNodesFromAssets;
  final bool _hasCustomEstablishConnection;
  final Future<bool> Function(String url) _establishConnection;
  final bool _hasCustomReconnectWebSocket;
  final Future<void> Function() _reconnectWebSocket;
  final Duration _connectionTimeout;

  List<String> _shuffledCandidates = const <String>[];
  Future<void>? _pendingConnect;

  /// Shuffled mobile candidate nodes retained from the most recent resolution.
  @visibleForTesting
  List<String> get shuffledCandidates =>
      List<String>.unmodifiable(_shuffledCandidates);

  static SharedPrefsService? _defaultPrefsProvider() => sharedPrefsService;

  static Future<bool> _defaultEstablishConnection(String url) async {
    if (zenon == null) {
      return false;
    }
    await NodeUtils.addOnWebSocketConnectedCallback();
    return await NodeUtils.establishConnectionToNode(url);
  }

  static Future<List<String>> _defaultLoadCommunityNodesFromAssets() async {
    List<dynamic> assetNodes = const <dynamic>[];
    try {
      final dynamic decoded = await loadJsonFromAssets(
        'assets/community-nodes.json',
      );
      if (decoded is List<dynamic>) {
        assetNodes = decoded;
      }
    } on Object catch (error, stackTrace) {
      Logger('MobileAutoNodeConnector').log(
        Level.WARNING,
        'Failed to load community nodes asset',
        error,
        stackTrace,
      );
    }
    return NodeUtils.mergeDefaultCommunityNodes(assetNodes);
  }

  bool _isUsableMobileNode(String? candidate) {
    if (candidate == null) {
      return false;
    }
    final String trimmed = candidate.trim();
    return trimmed.isNotEmpty &&
        trimmed != kEmbeddedNode &&
        trimmed != kLocalhostDefaultNodeUrl &&
        InputValidators.node(trimmed) == null;
  }

  Future<List<String>> _resolveRawCandidates() async {
    if (_communityNodes != null) {
      return _communityNodes;
    }
    if (kDefaultCommunityNodes.isNotEmpty) {
      return NodeUtils.mergeDefaultCommunityNodes(kDefaultCommunityNodes);
    }
    final List<String> loaded = await _loadCommunityNodesFromAssets();
    if (loaded.isNotEmpty) {
      final List<String> resolvedLoaded = _hasCustomAssetLoader
          ? loaded
          : NodeUtils.mergeDefaultCommunityNodes(loaded);
      if (kDefaultCommunityNodes.isEmpty) {
        kDefaultCommunityNodes = List<String>.of(resolvedLoaded);
      }
      return resolvedLoaded;
    }
    final List<String> fallback = List<String>.of(kDefaultPublicCommunityNodes);
    if (kDefaultCommunityNodes.isEmpty) {
      kDefaultCommunityNodes = List<String>.of(fallback);
    }
    return fallback;
  }

  List<String> _buildShuffledCandidates(List<String> rawCandidates) {
    final List<String> usable = <String>[];
    final Set<String> seen = <String>{};
    for (final String raw in rawCandidates) {
      final String candidate = raw.trim();
      if (!_isUsableMobileNode(candidate)) {
        continue;
      }
      if (seen.add(candidate.toLowerCase())) {
        usable.add(candidate);
      }
    }

    final List<String> secureNodes = usable
        .where((String node) => node.toLowerCase().startsWith('wss://'))
        .toList();
    if (secureNodes.isNotEmpty) {
      secureNodes.shuffle(_random);
      return secureNodes;
    }
    if (usable.isNotEmpty) {
      usable.shuffle(_random);
      return usable;
    }
    return const <String>[];
  }

  Future<void> _persistSelectedNode(String node) async {
    final SharedPrefsService? prefs = _prefsProvider();
    if (prefs == null) {
      return;
    }
    final Object? rawSaved = prefs.get(kSelectedNodeKey);
    final String? savedNode = rawSaved is String ? rawSaved.trim() : null;
    if (savedNode == node) {
      return;
    }
    try {
      await prefs.put(kSelectedNodeKey, node);
    } on Object catch (error, stackTrace) {
      Logger('MobileAutoNodeConnector').log(
        Level.WARNING,
        'Failed to persist selected mobile community node',
        error,
        stackTrace,
      );
    }
  }

  bool _isWebSocketAlreadyConnected() {
    if (_hasCustomEstablishConnection) {
      return false;
    }
    final Zenon? client = zenon;
    if (client == null) {
      return false;
    }
    final WebsocketStatus status = client.wsClient.status();
    return status == WebsocketStatus.running && !client.wsClient.isClosed();
  }

  Future<List<String>> _buildFailoverSequence(String activeNode) async {
    if (_shuffledCandidates.isEmpty) {
      final List<String> rawCandidates = await _resolveRawCandidates();
      _shuffledCandidates = _buildShuffledCandidates(rawCandidates);
    }

    final List<String> sequence = <String>[activeNode];
    final Set<String> seen = <String>{activeNode.toLowerCase()};
    for (final String candidate in _shuffledCandidates) {
      if (seen.add(candidate.toLowerCase())) {
        sequence.add(candidate);
      }
    }
    return sequence;
  }

  Future<bool> _tryConnectCandidate(String candidate) async {
    try {
      return await _establishConnection(candidate).timeout(
        _connectionTimeout,
        onTimeout: () {
          Logger(
            'MobileAutoNodeConnector',
          ).warning('Timed out connecting to mobile community node $candidate');
          return false;
        },
      );
    } on Object catch (error, stackTrace) {
      Logger('MobileAutoNodeConnector').log(
        Level.WARNING,
        'Failed to connect to mobile community node $candidate',
        error,
        stackTrace,
      );
      return false;
    }
  }

  Future<void> _invokeReconnectWebSocketSafely() async {
    try {
      await _reconnectWebSocket();
    } on Object catch (error, stackTrace) {
      Logger('MobileAutoNodeConnector').log(
        Level.WARNING,
        'Background mobile node connection failed',
        error,
        stackTrace,
      );
    }
  }

  @override
  Future<String?> ensureDefaultNodeSelected() async {
    final SharedPrefsService? prefs = _prefsProvider();
    final Object? rawSaved = prefs?.get(kSelectedNodeKey);
    final String? savedNode = rawSaved is String ? rawSaved.trim() : null;

    if (_isUsableMobileNode(savedNode)) {
      NodeUtils.setCurrentNode(savedNode);
      if (!_isWebSocketAlreadyConnected()) {
        NodeUtils.registerPendingOnboardingFailover(
          connectInBackground,
          forNode: savedNode!,
        );
      }
      return savedNode;
    }

    final List<String> rawCandidates = await _resolveRawCandidates();
    _shuffledCandidates = _buildShuffledCandidates(rawCandidates);

    if (_shuffledCandidates.isEmpty) {
      if (!_isUsableMobileNode(kCurrentNode)) {
        NodeUtils.setCurrentNode(null);
      }
      NodeUtils.clearPendingOnboardingFailover(connectInBackground);
      return kCurrentNode;
    }

    final String resolved = _shuffledCandidates.first;
    NodeUtils.setCurrentNode(resolved);
    await _persistSelectedNode(resolved);
    if (!_isWebSocketAlreadyConnected()) {
      NodeUtils.registerPendingOnboardingFailover(
        connectInBackground,
        forNode: resolved,
      );
    }
    return resolved;
  }

  @override
  Future<void> connectInBackground() {
    final Future<void>? inFlight = _pendingConnect;
    if (inFlight != null) {
      return inFlight;
    }
    final Future<void> connectFuture = _connectInBackgroundInternal();
    _pendingConnect = connectFuture;
    return connectFuture.whenComplete(() {
      if (identical(_pendingConnect, connectFuture)) {
        _pendingConnect = null;
      }
    });
  }

  Future<void> _connectInBackgroundInternal() async {
    NodeUtils.clearPendingOnboardingFailover(connectInBackground);
    if (!_isUsableMobileNode(kCurrentNode)) {
      await ensureDefaultNodeSelected();
      NodeUtils.clearPendingOnboardingFailover(connectInBackground);
    }
    final String? activeNode = kCurrentNode?.trim();
    if (!_isUsableMobileNode(activeNode)) {
      return;
    }

    if (_isWebSocketAlreadyConnected()) {
      return;
    }

    if (!_hasCustomEstablishConnection && _hasCustomReconnectWebSocket) {
      await _invokeReconnectWebSocketSafely();
      return;
    }

    final List<String> candidatesToTry = await _buildFailoverSequence(
      activeNode!,
    );

    bool failoverSucceeded = false;
    NodeUtils.isAutoNodeFailoverInFlight = true;
    try {
      for (final String candidate in candidatesToTry) {
        final bool connected = await _tryConnectCandidate(candidate);
        if (connected) {
          NodeUtils.setCurrentNode(candidate);
          await _persistSelectedNode(candidate);
          if (NodeUtils.isWebSocketConnectedToCurrentNode()) {
            await NodeUtils.reuseConnectedWebSocketForActiveWallet();
          }
          failoverSucceeded = true;
          break;
        }
        if (!_hasCustomEstablishConnection && zenon != null) {
          NodeUtils.stopWebSocketClient();
        }
      }
    } finally {
      NodeUtils.isAutoNodeFailoverInFlight = false;
    }

    if (failoverSucceeded) {
      await _invokeReconnectWebSocketSafely();
      return;
    }

    Logger('MobileAutoNodeConnector').warning(
      'All ${candidatesToTry.length} mobile community node candidate(s) '
      'failed initial connect; falling back to WebSocket reconnect loop '
      'for $activeNode',
    );
    await _invokeReconnectWebSocketSafely();
  }
}
