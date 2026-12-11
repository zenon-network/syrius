import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Lifecycle phase of an outgoing wallet transaction followed to momentum
/// confirmation.
enum InFlightTxStatus {
  /// Block is being signed / PoW generated / broadcast to the node.
  sending,

  /// Block was published and is awaiting inclusion in a momentum.
  waitingMomentum,

  /// Block has been confirmed in a momentum.
  confirmed,

  /// Block failed to broadcast or confirm.
  failed,
}

/// Immutable record of an outgoing in-flight account block.
@immutable
class InFlightTx {
  /// Creates an [InFlightTx].
  const InFlightTx({
    required this.id,
    required this.fromAddress,
    required this.label,
    required this.status,
    required this.createdAt,
    this.broadcastAt,
    this.hash,
    this.amountDisplay,
    this.symbol,
    this.recipientAddress,
    this.recipientLabel,
    this.momentumHeight,
    this.error,
    this.confirmedAt,
  });

  /// Unique tracker identifier.
  final String id;

  /// Published account-block hash once broadcast.
  final Hash? hash;

  /// Sender wallet address.
  final String fromAddress;

  /// Human-readable activity summary (e.g. `Sending 12.5 ZNN`).
  final String label;

  /// Optional formatted amount string (e.g. `12.5`).
  final String? amountDisplay;

  /// Optional token ticker (e.g. `ZNN`).
  final String? symbol;

  /// Optional recipient address.
  final String? recipientAddress;

  /// Optional contact or friendly label for [recipientAddress].
  final String? recipientLabel;

  /// Current confirmation status.
  final InFlightTxStatus status;

  /// Confirming momentum height once [status] is [InFlightTxStatus.confirmed].
  final int? momentumHeight;

  /// Optional failure error object.
  final Object? error;

  /// Creation timestamp (used for [InFlightTxStatus.sending] timeout).
  final DateTime createdAt;

  /// Timestamp when the block was broadcast and transitioned to
  /// [InFlightTxStatus.waitingMomentum] (used for momentum watch expiration).
  final DateTime? broadcastAt;

  /// Confirmation timestamp.
  final DateTime? confirmedAt;

  /// Whether this transaction is still in flight.
  bool get isActive =>
      status == InFlightTxStatus.sending ||
      status == InFlightTxStatus.waitingMomentum;

  /// Returns a copy with selectively updated fields.
  InFlightTx copyWith({
    Hash? hash,
    InFlightTxStatus? status,
    int? momentumHeight,
    Object? error,
    DateTime? broadcastAt,
    DateTime? confirmedAt,
  }) {
    return InFlightTx(
      id: id,
      hash: hash ?? this.hash,
      fromAddress: fromAddress,
      label: label,
      amountDisplay: amountDisplay,
      symbol: symbol,
      recipientAddress: recipientAddress,
      recipientLabel: recipientLabel,
      status: status ?? this.status,
      momentumHeight: momentumHeight ?? this.momentumHeight,
      error: error ?? this.error,
      createdAt: createdAt,
      broadcastAt: broadcastAt ?? this.broadcastAt,
      confirmedAt: confirmedAt ?? this.confirmedAt,
    );
  }
}

/// Injectable RPC lookup used to poll momentum confirmation for [hash].
typedef AccountBlockByHashFetcher = Future<AccountBlock?> Function(Hash hash);

/// Tracks outgoing account blocks from broadcast through momentum
/// confirmation, powering the bottom Status Strip, Home's Pending card, and
/// post-confirmation refreshes (Screens 01 & 12).
class InFlightTxTracker extends ChangeNotifier {
  /// Creates an [InFlightTxTracker].
  InFlightTxTracker({
    AccountBlockByHashFetcher? blockFetcher,
    this._pollInterval = const Duration(seconds: 3),
    this._maxWatchDuration = const Duration(minutes: 5),
    this._sendingTimeout = const Duration(minutes: 5),
    this._blockFetchTimeout = const Duration(seconds: 15),
    DateTime Function()? now,
    this.onAnyConfirmed,
  }) : _blockFetcher = blockFetcher ?? _defaultBlockFetcher,
       _now = now ?? DateTime.now;

  final AccountBlockByHashFetcher _blockFetcher;
  final Duration _pollInterval;
  final Duration _maxWatchDuration;
  final Duration _sendingTimeout;
  final Duration _blockFetchTimeout;
  final DateTime Function() _now;

  /// Optional global callback fired whenever any tracked block confirms in a
  /// momentum (e.g. to refresh balances and activity).
  void Function(InFlightTx confirmed)? onAnyConfirmed;

  final List<InFlightTx> _items = <InFlightTx>[];
  final Map<String, void Function(InFlightTx)> _confirmCallbacks =
      <String, void Function(InFlightTx)>{};
  Timer? _pollTimer;
  int _nextId = 1;
  int _generation = 0;
  int? _pollingGeneration;
  bool _disposed = false;

  /// All currently active (sending or awaiting momentum) transactions.
  List<InFlightTx> get activeTransactions => List<InFlightTx>.unmodifiable(
    _items.where((InFlightTx tx) => tx.isActive),
  );

  /// Active transactions filtered for [address] (or all when [address] is
  /// null/empty).
  List<InFlightTx> activeForAddress(String? address) {
    if (address == null || address.isEmpty) {
      return activeTransactions;
    }
    return List<InFlightTx>.unmodifiable(
      _items.where((InFlightTx tx) => tx.isActive && tx.fromAddress == address),
    );
  }

  /// Looks up a currently tracked transaction by [id], or `null` if absent.
  InFlightTx? findById(String? id) {
    if (id == null || id.isEmpty) {
      return null;
    }
    for (final InFlightTx tx in _items) {
      if (tx.id == id) {
        return tx;
      }
    }
    return null;
  }

  /// Finds the oldest currently [InFlightTxStatus.sending] entry matching
  /// [fromAddress] (and optionally [recipientAddress]), or `null` if none.
  InFlightTx? findActiveSending({
    required String fromAddress,
    String? recipientAddress,
  }) {
    for (final InFlightTx tx in _items) {
      if (tx.status != InFlightTxStatus.sending ||
          tx.fromAddress != fromAddress) {
        continue;
      }
      if (recipientAddress != null &&
          tx.recipientAddress != null &&
          tx.recipientAddress != recipientAddress) {
        continue;
      }
      return tx;
    }
    return null;
  }

  /// Whether at least one outgoing block is currently in flight.
  bool get hasActive => _items.any((InFlightTx tx) => tx.isActive);

  /// Most recent active transaction for compact display in the Status Strip.
  InFlightTx? get primaryActive {
    for (final InFlightTx tx in _items.reversed) {
      if (tx.isActive) {
        return tx;
      }
    }
    return null;
  }

  /// Registers a transaction as currently broadcasting and returns its
  /// tracker ID. Starts safety timeout polling so stalled sends cannot stick
  /// indefinitely.
  String trackSending({
    required String fromAddress,
    required String label,
    String? amountDisplay,
    String? symbol,
    String? recipientAddress,
    String? recipientLabel,
  }) {
    final String id = 'tx_${_nextId++}';
    _items.add(
      InFlightTx(
        id: id,
        fromAddress: fromAddress,
        label: label,
        amountDisplay: amountDisplay,
        symbol: symbol,
        recipientAddress: recipientAddress,
        recipientLabel: recipientLabel,
        status: InFlightTxStatus.sending,
        createdAt: _now(),
      ),
    );
    notifyListeners();
    _ensurePolling();
    return id;
  }

  /// Transitions [id] to [InFlightTxStatus.waitingMomentum] and starts polling
  /// until [hash] receives a confirming momentum.
  void markBroadcast(
    String id, {
    required Hash hash,
    void Function(InFlightTx confirmed)? onConfirmed,
  }) {
    final int idx = _items.indexWhere((InFlightTx tx) => tx.id == id);
    if (idx < 0) {
      return;
    }
    _items[idx] = _items[idx].copyWith(
      hash: hash,
      status: InFlightTxStatus.waitingMomentum,
      broadcastAt: _now(),
    );
    if (onConfirmed != null) {
      _confirmCallbacks[id] = onConfirmed;
    }
    notifyListeners();
    _ensurePolling();
  }

  /// Convenience helper for tracking a block that has already been broadcast.
  String trackPublishedBlock({
    required Hash hash,
    required String fromAddress,
    required String label,
    String? amountDisplay,
    String? symbol,
    String? recipientAddress,
    String? recipientLabel,
    void Function(InFlightTx confirmed)? onConfirmed,
  }) {
    final String id = trackSending(
      fromAddress: fromAddress,
      label: label,
      amountDisplay: amountDisplay,
      symbol: symbol,
      recipientAddress: recipientAddress,
      recipientLabel: recipientLabel,
    );
    markBroadcast(id, hash: hash, onConfirmed: onConfirmed);
    return id;
  }

  /// Marks [id] as failed and removes it from active tracking.
  void markFailed(String id, {Object? error}) {
    final int idx = _items.indexWhere((InFlightTx tx) => tx.id == id);
    if (idx < 0) {
      return;
    }
    _items.removeAt(idx);
    _confirmCallbacks.remove(id);
    _stopPollingIfIdle();
    notifyListeners();
  }

  /// Removes [id] from tracking.
  void dismiss(String id) {
    final int before = _items.length;
    _items.removeWhere((InFlightTx tx) => tx.id == id);
    _confirmCallbacks.remove(id);
    _stopPollingIfIdle();
    if (_items.length != before) {
      notifyListeners();
    }
  }

  /// Clears all tracked in-flight transactions (e.g. when locking the wallet),
  /// incrementing the tracker generation so any in-flight confirmation lookups
  /// from the previous session are discarded cleanly.
  void clear() {
    _generation += 1;
    final bool hadAny = _items.isNotEmpty;
    _items.clear();
    _confirmCallbacks.clear();
    _pollTimer?.cancel();
    _pollTimer = null;
    if (hadAny && !_disposed) {
      notifyListeners();
    }
  }

  void _ensurePolling() {
    if (_disposed || _pollTimer != null) {
      return;
    }
    _pollTimer = Timer.periodic(_pollInterval, (_) {
      unawaited(pollNow());
    });
  }

  void _stopPollingIfIdle() {
    if (!hasActive) {
      _pollTimer?.cancel();
      _pollTimer = null;
    }
  }

  /// Polls all active transactions once: expires stalled `sending` entries past
  /// [_sendingTimeout] and polls `waitingMomentum` entries for confirmation.
  Future<void> pollNow() async {
    if (_disposed || _pollingGeneration == _generation) {
      return;
    }
    if (!hasActive) {
      _stopPollingIfIdle();
      return;
    }

    final int pollGeneration = _generation;
    _pollingGeneration = pollGeneration;
    bool changed = false;
    final List<InFlightTx> confirmedBatch = <InFlightTx>[];
    try {
      final DateTime now = _now();

      // Expire stalled sending entries so a lost/unmounted send never sticks.
      final int beforeSending = _items.length;
      _items.removeWhere((InFlightTx tx) {
        final bool expired =
            tx.status == InFlightTxStatus.sending &&
            now.difference(tx.createdAt) >= _sendingTimeout;
        if (expired) {
          _confirmCallbacks.remove(tx.id);
        }
        return expired;
      });
      if (_items.length != beforeSending) {
        changed = true;
      }

      final List<InFlightTx> waiting = _items
          .where(
            (InFlightTx tx) =>
                tx.status == InFlightTxStatus.waitingMomentum &&
                tx.hash != null,
          )
          .toList();

      final List<InFlightTx> toPoll = <InFlightTx>[];
      for (final InFlightTx tx in waiting) {
        final DateTime watchStart = tx.broadcastAt ?? tx.createdAt;
        if (now.difference(watchStart) >= _maxWatchDuration) {
          _items.removeWhere((InFlightTx item) => item.id == tx.id);
          _confirmCallbacks.remove(tx.id);
          changed = true;
          continue;
        }
        toPoll.add(tx);
      }

      if (toPoll.isNotEmpty && !_disposed && _generation == pollGeneration) {
        final List<({InFlightTx tx, AccountBlock? block})> polledResults =
            await Future.wait<({InFlightTx tx, AccountBlock? block})>(
              toPoll.map((InFlightTx tx) async {
                try {
                  final AccountBlock? block = await _blockFetcher(
                    tx.hash!,
                  ).timeout(_blockFetchTimeout);
                  return (tx: tx, block: block);
                } on Object catch (error, stackTrace) {
                  Logger('InFlightTxTracker').log(
                    Level.FINE,
                    'Polling block ${tx.hash} failed; will retry',
                    error,
                    stackTrace,
                  );
                  return (tx: tx, block: null);
                }
              }),
            );

        if (!_disposed && _generation == pollGeneration) {
          for (final ({InFlightTx tx, AccountBlock? block}) entry
              in polledResults) {
            final AccountBlockConfirmationDetail? detail =
                entry.block?.confirmationDetail;
            if (detail != null) {
              final bool stillTracked = _items.any(
                (InFlightTx item) => item.id == entry.tx.id,
              );
              if (!stillTracked) {
                continue;
              }
              final InFlightTx confirmed = entry.tx.copyWith(
                status: InFlightTxStatus.confirmed,
                momentumHeight: detail.momentumHeight,
                confirmedAt: _now(),
              );
              _items.removeWhere((InFlightTx item) => item.id == entry.tx.id);
              confirmedBatch.add(confirmed);
              changed = true;
            }
          }
        }
      }
    } finally {
      if (_pollingGeneration == pollGeneration) {
        _pollingGeneration = null;
      }
    }

    if (_disposed || _generation != pollGeneration) {
      return;
    }
    _stopPollingIfIdle();
    if (changed) {
      notifyListeners();
      if (_disposed || _generation != pollGeneration) {
        return;
      }
    }
    for (final InFlightTx confirmed in confirmedBatch) {
      if (_disposed || _generation != pollGeneration) {
        return;
      }
      final void Function(InFlightTx)? cb = _confirmCallbacks.remove(
        confirmed.id,
      );
      cb?.call(confirmed);
      if (_disposed || _generation != pollGeneration) {
        return;
      }
      onAnyConfirmed?.call(confirmed);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _generation += 1;
    _pollTimer?.cancel();
    _pollTimer = null;
    _confirmCallbacks.clear();
    super.dispose();
  }

  static Future<AccountBlock?> _defaultBlockFetcher(Hash hash) async {
    final Zenon? client = zenon;
    if (client == null) {
      return null;
    }
    return await client.ledger.getAccountBlockByHash(hash);
  }
}
