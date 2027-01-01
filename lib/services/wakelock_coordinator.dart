import 'dart:async';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:logging/logging.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

/// A reason to keep the computer awake.
enum WakelockHolder {
  /// The embedded node is running.
  embeddedNode,

  /// An incoming P2P swap is waiting for its preimage.
  p2pSwaps,
}

/// Shares the single OS wakelock between independent [WakelockHolder]s.
///
/// The wakelock is enabled while at least one holder needs it. It is never
/// enabled twice in a row: on Linux every [WakelockPlus.enable] opens another
/// portal inhibitor, and [WakelockPlus.disable] only closes the latest one.
///
/// Power management is best-effort, so [acquire] and [release] return
/// immediately and failures are only logged. A failed change is retried the
/// next time either method is called.
class WakelockCoordinator {
  /// Creates a wakelock coordinator. The app shares [instance].
  @visibleForTesting
  WakelockCoordinator({
    this._enable = WakelockPlus.enable,
    this._disable = WakelockPlus.disable,
  });

  /// The coordinator for the app's OS wakelock.
  static final WakelockCoordinator instance = WakelockCoordinator();

  final Logger _logger = Logger('WakelockCoordinator');
  final Future<void> Function() _enable;
  final Future<void> Function() _disable;
  final Set<WakelockHolder> _holders = <WakelockHolder>{};

  /// The last state the OS confirmed, or `null` if the last change failed.
  bool? _applied = false;
  bool _isApplying = false;

  /// Keeps the computer awake until [holder] is released.
  void acquire(WakelockHolder holder) {
    _holders.add(holder);
    unawaited(_apply());
  }

  /// Lets the computer sleep once no other holder needs it awake.
  void release(WakelockHolder holder) {
    _holders.remove(holder);
    unawaited(_apply());
  }

  Future<void> _apply() async {
    if (_isApplying) {
      return;
    }
    _isApplying = true;
    try {
      // Holders can change while the OS call is pending, so check again after.
      while (_applied != _holders.isNotEmpty) {
        final bool enable = _holders.isNotEmpty;
        _applied = null;
        await (enable ? _enable() : _disable());
        _applied = enable;
      }
    } on Object catch (error, stackTrace) {
      _logger.log(Level.WARNING, 'wakelock change failed', error, stackTrace);
    } finally {
      _isApplying = false;
    }
  }
}
