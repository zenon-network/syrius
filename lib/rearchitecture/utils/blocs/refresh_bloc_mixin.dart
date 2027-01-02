import 'dart:async';
import 'dart:ui';

import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/utils/node_utils.dart';

/// Mixin that subscribes a BLoC to Zenon WebSocket reconnect events so it can
/// refresh stale data after a connection restart.
mixin RefreshBlocMixin {
  StreamSubscription<bool>? _restartWsStreamSubscription;
  StreamSubscription<void>? _nodeConnectedSubscription;

  /// Subscribes to [restartedStream] (defaulting to
  /// `zenon?.wsClient.restartedStream`) and invokes
  /// [onWsConnectionRestartedCallback] whenever a reconnect succeeds (`true`).
  ///
  /// Any previous subscription is cancelled before registering the new one.
  void listenToWsRestart(
    VoidCallback onWsConnectionRestartedCallback, {
    Stream<bool>? restartedStream,
  }) {
    unawaited(_restartWsStreamSubscription?.cancel());
    _restartWsStreamSubscription = null;

    final Stream<bool>? stream =
        restartedStream ?? zenon?.wsClient.restartedStream;
    if (stream == null) {
      return;
    }

    _restartWsStreamSubscription = stream.listen(
      (bool restarted) {
        if (restarted) {
          onWsConnectionRestartedCallback();
        }
      },
    );
  }

  /// Invokes [onNodeConnectedCallback] whenever the selected node is connected
  /// and ready for requests, including the first connection of a session, which
  /// [listenToWsRestart] does not report.
  ///
  /// Use it to retry a request that failed because no node was connected yet.
  /// [connectedStream] defaults to [NodeUtils.nodeConnectedStream].
  ///
  /// Any previous subscription is cancelled before registering the new one.
  void listenToNodeConnected(
    VoidCallback onNodeConnectedCallback, {
    Stream<void>? connectedStream,
  }) {
    unawaited(_nodeConnectedSubscription?.cancel());
    _nodeConnectedSubscription =
        (connectedStream ?? NodeUtils.nodeConnectedStream).listen(
          (_) => onNodeConnectedCallback(),
        );
  }

  /// Cancels the active WebSocket restart and node connection subscriptions, if
  /// any.
  Future<void> cancelStreamSubscription() async {
    final StreamSubscription<bool>? subscription = _restartWsStreamSubscription;
    final StreamSubscription<void>? connectedSubscription =
        _nodeConnectedSubscription;
    _restartWsStreamSubscription = null;
    _nodeConnectedSubscription = null;
    await subscription?.cancel();
    await connectedSubscription?.cancel();
  }
}
