import 'dart:math';

import 'package:logging/logging.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/services/shared_prefs_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:zenon_syrius_wallet_flutter/utils/functions.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/utils/input_validators.dart';
import 'package:zenon_syrius_wallet_flutter/utils/node_utils.dart';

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
  /// not already connected or connecting.
  Future<void> connectInBackground();
}

/// Default [MobileAutoNodeConnector] delegating to [NodeUtils] and
/// `assets/community-nodes.json` per `docs/mobile/syrius-mobile-spec.md` §3.2.
final class DefaultMobileAutoNodeConnector implements MobileAutoNodeConnector {
  /// Creates a [DefaultMobileAutoNodeConnector].
  DefaultMobileAutoNodeConnector({
    this._capabilities,
    SharedPrefsService? Function()? prefsProvider,
    this._communityNodes,
    this._random,
    Future<List<String>> Function()? loadCommunityNodesFromAssets,
    Future<void> Function()? reconnectWebSocket,
  }) : _prefsProvider = prefsProvider ?? _defaultPrefsProvider,
       _loadCommunityNodesFromAssets =
           loadCommunityNodesFromAssets ?? _defaultLoadCommunityNodesFromAssets,
       _reconnectWebSocket =
           reconnectWebSocket ?? NodeUtils.reconnectWebSocketIfNeeded;

  final PlatformCapabilities? _capabilities;
  final SharedPrefsService? Function() _prefsProvider;
  final List<String>? _communityNodes;
  final Random? _random;
  final Future<List<String>> Function() _loadCommunityNodesFromAssets;
  final Future<void> Function() _reconnectWebSocket;

  static SharedPrefsService? _defaultPrefsProvider() => sharedPrefsService;

  static Future<List<String>> _defaultLoadCommunityNodesFromAssets() async {
    try {
      final dynamic decoded = await loadJsonFromAssets(
        'assets/community-nodes.json',
      );
      if (decoded is! List<dynamic>) {
        return const <String>[];
      }
      return decoded
          .map((dynamic entry) => entry.toString())
          .where((String node) => InputValidators.node(node) == null)
          .toList();
    } on Object catch (error, stackTrace) {
      Logger('MobileAutoNodeConnector').log(
        Level.WARNING,
        'Failed to load community nodes asset',
        error,
        stackTrace,
      );
      return const <String>[];
    }
  }

  PlatformCapabilities get _caps => _capabilities ?? platformCapabilities;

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

  @override
  Future<String?> ensureDefaultNodeSelected() async {
    final SharedPrefsService? prefs = _prefsProvider();
    final Object? rawSaved = prefs?.get(kSelectedNodeKey);
    final String? savedNode = rawSaved is String ? rawSaved.trim() : null;

    if (_isUsableMobileNode(savedNode)) {
      kCurrentNode = savedNode;
      return savedNode;
    }

    List<String> candidates = _communityNodes ?? kDefaultCommunityNodes;
    if (candidates.isEmpty) {
      final List<String> loaded = await _loadCommunityNodesFromAssets();
      if (loaded.isNotEmpty) {
        if (kDefaultCommunityNodes.isEmpty) {
          kDefaultCommunityNodes = List<String>.of(loaded);
        }
        candidates = loaded;
      }
    }

    final String? resolved = NodeUtils.resolveDefaultNode(
      capabilities: _caps.supportsEmbeddedNode
          ? const RuntimePlatformCapabilities.android()
          : _caps,
      communityNodes: candidates,
      random: _random,
    );
    if (resolved == null) {
      if (!_isUsableMobileNode(kCurrentNode)) {
        kCurrentNode = null;
      }
      return kCurrentNode;
    }

    kCurrentNode = resolved;
    if (prefs != null) {
      try {
        await prefs.put(kSelectedNodeKey, resolved);
      } on Object catch (error, stackTrace) {
        Logger('MobileAutoNodeConnector').log(
          Level.WARNING,
          'Failed to persist selected mobile community node',
          error,
          stackTrace,
        );
      }
    }
    return resolved;
  }

  @override
  Future<void> connectInBackground() async {
    if (!_isUsableMobileNode(kCurrentNode)) {
      await ensureDefaultNodeSelected();
    }
    if (!_isUsableMobileNode(kCurrentNode)) {
      return;
    }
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
}
