import 'dart:async';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:json_annotation/json_annotation.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart' hide zenon;
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/main_app_container.dart'
    show Tabs;
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

part 'node_sync_status_cubit.g.dart';

part 'node_sync_status_state.dart';

/// Cubit responsible for fetching the sync state - [SyncState] - and sending
/// the states update - [NodeSyncStatusState] - back to the widget
///
/// [SyncState] is not related to [NodeSyncStatusState], doesn't handle UI
/// updates.
///
/// [NodeSyncStatusState] along with [TimerStatus] updates the UI of the
/// [NodeSyncStatusIcon] widget
class NodeSyncStatusCubit
    extends TimerCubit<Pair<SyncState, SyncInfo>, NodeSyncStatusState> {
  /// Creates a NodeSyncStatusCubit using the super-initializer parameters
  NodeSyncStatusCubit({
    required super.zenon,
    required this._syncMonitor,
    super.initialState = const NodeSyncStatusState(),
    @visibleForTesting
    AutoReceiveTxWorker? Function()? autoReceiveWorkerProvider,
    @visibleForTesting Future<void> Function()? onPostSyncSweep,
  }) : _autoReceiveWorkerProvider =
           autoReceiveWorkerProvider ?? _defaultAutoReceiveWorkerProvider,
       _onPostSyncSweep = onPostSyncSweep ?? _defaultPostSyncSweep,
       super(refreshInterval: kNodeSyncStatusRefreshInterval);

  final NodeSyncMonitor _syncMonitor;
  final AutoReceiveTxWorker? Function() _autoReceiveWorkerProvider;
  final Future<void> Function() _onPostSyncSweep;

  /// Backed-off poll interval once the node is in steady [SyncState.syncDone],
  /// since WebSocket `toMomentums` streams new heights live.
  static const Duration kSteadySyncedRefreshInterval = Duration(seconds: 30);

  SyncState _lastSyncState = SyncState.unknown;
  int _syncSessionGeneration = 0;
  bool _sawUnsyncedObservation = false;

  static AutoReceiveTxWorker? _defaultAutoReceiveWorkerProvider() =>
      sl.isRegistered<AutoReceiveTxWorker>() ? sl<AutoReceiveTxWorker>() : null;

  static Future<void> _defaultPostSyncSweep() async {
    await NodeUtils.getUnreceivedTransactions();
    if (sl.isRegistered<AutoReceiveTxWorker>()) {
      await sl<AutoReceiveTxWorker>().autoReceive();
    }
  }

  @override
  bool get shouldSkipScheduledRefresh => kCurrentPage == Tabs.lock;

  @override
  Duration get nextRefreshInterval =>
      _lastSyncState == SyncState.syncDone && kCurrentPage != Tabs.lock
      ? kSteadySyncedRefreshInterval
      : refreshInterval;

  /// Clears cached sync status and hysteresis state from the previous node and
  /// immediately triggers a fresh fetch against the newly selected node.
  Future<void> resetForNodeSwitch() async {
    if (isClosed) {
      return;
    }
    _syncSessionGeneration += 1;
    invalidatePendingFetches();
    _syncMonitor.invalidate();
    _lastSyncState = SyncState.unknown;
    _sawUnsyncedObservation = false;
    emit(const NodeSyncStatusState(status: TimerStatus.loading));
    await fetchDataPeriodically();
  }

  @override
  Future<Pair<SyncState, SyncInfo>> fetch() async {
    final int sessionGeneration = _syncSessionGeneration;
    if (zenon.wsClient.status() == WebsocketStatus.running) {
      final SyncInfo syncInfo = await _syncMonitor.fetch();
      if (sessionGeneration != _syncSessionGeneration) {
        return Pair<SyncState, SyncInfo>(_lastSyncState, syncInfo);
      }
      if (!syncInfo.isSynced) {
        _sawUnsyncedObservation = true;
      }
      final SyncState previousSyncState = _lastSyncState;
      final bool stateTransitioned =
          _lastSyncState != syncInfo.state &&
          (syncInfo.state == SyncState.syncDone || syncInfo.isClearlyBehind);
      if (stateTransitioned) {
        _lastSyncState = syncInfo.state;
      }
      final AutoReceiveTxWorker? worker = _autoReceiveWorkerProvider();
      final bool workerDroppedHashes =
          worker?.hasDroppedHashesWhileUnsynced ?? false;
      // Only skip the initial post-connect 5-second unreceived sweep when the
      // session started cleanly in `syncDone` with zero unsynced observations
      // and zero dropped hashes in AutoReceiveTxWorker. Any unsynced
      // observation (including `targetHeight == 0`), dropped hash, or recovery
      // from a behind/syncing state triggers the post-sync sweep.
      final bool shouldSweepAfterSync =
          syncInfo.state == SyncState.syncDone &&
          ((stateTransitioned && previousSyncState != SyncState.unknown) ||
              _sawUnsyncedObservation ||
              workerDroppedHashes);
      if (shouldSweepAfterSync) {
        _sawUnsyncedObservation = false;
        worker?.clearDroppedHashesWhileUnsynced();
        unawaited(
          Future<void>.delayed(const Duration(seconds: 5)).then((_) async {
            if (isClosed || sessionGeneration != _syncSessionGeneration) {
              return;
            }
            await _onPostSyncSweep();
          }),
        );
      }
      return Pair<SyncState, SyncInfo>(_lastSyncState, syncInfo);
    }

    final SyncInfo placeholderSyncInfo = SyncInfo.fromJson(<String, dynamic>{
      'state': 0,
      'currentHeight': 0,
      'targetHeight': 0,
    });
    return Pair<SyncState, SyncInfo>(_lastSyncState, placeholderSyncInfo);
  }

  @override
  NodeSyncStatusState? fromJson(Map<String, dynamic> json) =>
      NodeSyncStatusState.fromJson(json);

  @override
  Map<String, dynamic>? toJson(NodeSyncStatusState state) => state.toJson();
}
