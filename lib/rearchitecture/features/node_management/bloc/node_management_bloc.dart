import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';
import 'package:zenon_syrius_wallet_flutter/embedded_node/embedded_node_storage.dart';
import 'package:zenon_syrius_wallet_flutter/model/model.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/node_management/repository/node_management_repository.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';

part 'node_management_event.dart';
part 'node_management_state.dart';

/// Manages node selection, custom node CRUD, chain identifier updates, and
/// auto-receive toggle for both Settings NodeManagementCard and
/// NodeManagementScreen.
class NodeManagementBloc
    extends Bloc<NodeManagementEvent, NodeManagementState> {
  /// Creates a [NodeManagementBloc].
  factory NodeManagementBloc({
    required bool checkChainIdMismatch,
    required bool resetHtlcBlockHeightOnChange,
    NodeManagementRepository? repository,
    bool shuffleCommunityNodes = true,
  }) {
    final NodeManagementRepository resolvedRepository =
        repository ?? DefaultNodeManagementRepository();
    if (shuffleCommunityNodes) {
      resolvedRepository.shuffleCommunityNodes();
    }
    final String fallbackNode = platformCapabilities.supportsEmbeddedNode
        ? kEmbeddedNode
        : (NodeUtils.resolveDefaultNode() ?? '');
    final String currentNode = resolvedRepository.getCurrentNode(
      fallback: fallbackNode,
    );
    final int clientChainId = resolvedRepository.getClientChainId();
    final EmbeddedNodeChainStatus? embeddedStatus = resolvedRepository
        .getEmbeddedNodeChainStatus(clientChainId);
    return NodeManagementBloc._(
      repository: resolvedRepository,
      checkChainIdMismatch: checkChainIdMismatch,
      resetHtlcBlockHeightOnChange: resetHtlcBlockHeightOnChange,
      initialState: NodeManagementState(
        nodes: resolvedRepository.getAvailableNodes(),
        selectedNode: currentNode,
        confirmedNode: currentNode,
        clientChainId: clientChainId,
        connectedNodeChainId: kNodeChainId ?? kChainIdDefaultValue,
        autoReceive: resolvedRepository.getAutoReceive(),
        embeddedNodeDataPath:
            embeddedStatus?.dataPath ?? _safeDataPathForChainId(clientChainId),
        embeddedChainConfig:
            embeddedStatus?.config ?? const EmbeddedNodeChainConfig(),
        effectiveEmbeddedGenesisPath: embeddedStatus?.effectiveGenesisFilePath,
        isEmbeddedGenesisAutoDetected:
            embeddedStatus?.isGenesisAutoDetected ?? false,
        embeddedNodeConfigError: embeddedStatus?.configError,
        embeddedExternalConfig:
            embeddedStatus?.externalConfig ??
            const EmbeddedNodeExternalConfigInfo(),
      ),
    );
  }

  NodeManagementBloc._({
    required this._repository,
    required this._checkChainIdMismatch,
    required this._resetHtlcBlockHeightOnChange,
    required NodeManagementState initialState,
  }) : super(initialState) {
    on<NodeManagementChainIdLoaded>(_onChainIdLoaded);
    on<NodeManagementConnectedChainIdSynced>(_onConnectedChainIdSynced);
    on<NodeManagementNodeSelected>(_onNodeSelected);
    on<NodeManagementConfirmNodeRequested>(_onConfirmNodeRequested);
    on<NodeManagementChainIdMismatchResolved>(_onChainIdMismatchResolved);
    on<NodeManagementAddNodeRequested>(_onAddNodeRequested);
    on<NodeManagementEditNodeRequested>(_onEditNodeRequested);
    on<NodeManagementDeleteNodeRequested>(_onDeleteNodeRequested);
    on<NodeManagementChainIdChanged>(_onChainIdChanged);
    on<NodeManagementWipeEmbeddedNodeRequested>(_onWipeEmbeddedNodeRequested);
    on<NodeManagementRestartEmbeddedNodeRequested>(
      _onRestartEmbeddedNodeRequested,
    );
    on<NodeManagementEmbeddedChainConfigSaved>(_onEmbeddedChainConfigSaved);
    on<NodeManagementEmbeddedStatusRefreshed>(_onEmbeddedStatusRefreshed);
    on<NodeManagementApproveExternalConfigRequested>(
      _onApproveExternalConfigRequested,
    );
    on<NodeManagementAutoReceiveToggled>(_onAutoReceiveToggled);
  }

  static String _safeDataPathForChainId(int chainId) {
    if (chainId <= 0) {
      return '';
    }
    try {
      return EmbeddedNodeStorage.dataPathForChainId(chainId);
    } on Object {
      return '';
    }
  }

  static String _safeConfigPathForError() {
    try {
      return EmbeddedNodeStorage.configPathForRoot();
    } on Object {
      return 'config.json';
    }
  }

  static String _safeDefaultGenesisPathForChainId(int chainId) {
    try {
      return EmbeddedNodeStorage.defaultGenesisPathForChainId(chainId);
    } on Object {
      return 'genesis.json';
    }
  }

  static bool _willTargetChainRewriteConfigForStatus({
    required int chainId,
    required EmbeddedNodeChainStatus? status,
  }) {
    if (chainId != kChainIdDefaultValue) {
      return true;
    }
    if (status == null) {
      return false;
    }
    return !status.config.isEmpty || status.externalConfig.isSyriusManaged;
  }

  final NodeManagementRepository _repository;
  final bool _checkChainIdMismatch;
  final bool _resetHtlcBlockHeightOnChange;
  int? _activeNodeConnectionOperationId;
  int _nextNodeConnectionOperationId = 0;
  int _nodeConnectionEpoch = 0;
  bool _nodeSwitchInFlight = false;
  int? _deferredConnectedChainId;
  Future<void>? _pendingEmbeddedStop;
  Future<void>? _pendingExternalConfigApproval;

  Future<void> _awaitPendingExternalConfigApproval() async {
    final Future<void>? pending = _pendingExternalConfigApproval;
    if (pending != null) {
      await pending;
    }
  }

  int? _tryAcquireNodeConnectionOperation({bool isNodeSwitch = false}) {
    if (_activeNodeConnectionOperationId != null) {
      return null;
    }
    final int operationId = ++_nextNodeConnectionOperationId;
    _activeNodeConnectionOperationId = operationId;
    if (isNodeSwitch) {
      _nodeConnectionEpoch += 1;
      _nodeSwitchInFlight = true;
      _deferredConnectedChainId = null;
    }
    return operationId;
  }

  void _promoteToNodeSwitch() {
    if (!_nodeSwitchInFlight) {
      _nodeConnectionEpoch += 1;
      _nodeSwitchInFlight = true;
      _deferredConnectedChainId = null;
    }
  }

  void _releaseNodeConnectionOperation(int operationId) {
    if (_activeNodeConnectionOperationId == operationId) {
      _activeNodeConnectionOperationId = null;
      _nodeSwitchInFlight = false;
    }
  }

  int _reconcileDeferredConnectedChainId({
    required NodeConnectionSnapshot liveSnapshotAtStart,
    required int fallback,
  }) {
    final int? deferred = _deferredConnectedChainId;
    _deferredConnectedChainId = null;
    final NodeConnectionSnapshot liveNow =
        NodeUtils.connectionStateListenable.value;
    final bool liveMatchesConfirmedNode =
        liveNow.currentNode == null ||
        liveNow.currentNode == state.confirmedNode;
    if (liveMatchesConfirmedNode &&
        liveNow.connectedNodeChainId != null &&
        liveNow.revision != liveSnapshotAtStart.revision) {
      return liveNow.connectedNodeChainId!;
    }
    if (deferred != null) {
      return deferred;
    }
    return fallback;
  }

  Future<int> _verifyEmbeddedLiveChainId({required int expectedChainId}) async {
    final int liveChainId = await _repository.getFrontierChainId();
    if (liveChainId != expectedChainId) {
      throw LocalizedSyriusException(
        SyriusErrorCode.embeddedNodeChainIdMismatch,
        arguments: <String, Object>{
          'actualChainId': liveChainId,
          'expectedChainId': expectedChainId,
        },
      );
    }
    return liveChainId;
  }

  Future<void> _safeReportError(Object error, String title) async {
    try {
      await _repository.reportError(error, title);
    } on Object catch (reportError, reportStackTrace) {
      addError(reportError, reportStackTrace);
    }
  }

  Future<void> _safeStopEmbeddedNode() async {
    final Future<void>? inFlight = _pendingEmbeddedStop;
    if (inFlight != null) {
      await inFlight;
      return;
    }
    final Future<void> stopFuture = () async {
      try {
        await _repository.stopEmbeddedNode();
      } on Object catch (stopError, stopStackTrace) {
        addError(stopError, stopStackTrace);
      }
    }();
    _pendingEmbeddedStop = stopFuture;
    try {
      await stopFuture;
    } finally {
      if (identical(_pendingEmbeddedStop, stopFuture)) {
        _pendingEmbeddedStop = null;
      }
    }
  }

  Future<bool> _waitForPendingEmbeddedStopIfNeeded(String node) async {
    if (node != kEmbeddedNode) {
      return true;
    }
    final Future<void>? pendingStop = _pendingEmbeddedStop;
    if (pendingStop != null) {
      await pendingStop;
    }
    return await _repository.waitForPendingEmbeddedStop();
  }

  /// Awaits any in-flight background embedded-node stop before invoking
  /// [NodeManagementRepository.stopEmbeddedNode] directly so errors are
  /// propagated instead of swallowed before destructive operations like wipe
  /// or restart.
  Future<void> _stopEmbeddedNodeStrictly() async {
    final Future<void>? inFlight = _pendingEmbeddedStop;
    if (inFlight != null) {
      await inFlight;
    }
    await _repository.stopEmbeddedNode();
  }

  EmbeddedNodeChainStatus? _safeGetEmbeddedChainStatus(int chainId) {
    try {
      return _repository.getEmbeddedNodeChainStatus(chainId);
    } on Object {
      return null;
    }
  }

  NodeManagementState _applyEmbeddedStatus(
    NodeManagementState base, {
    required int chainId,
    required EmbeddedNodeChainStatus? status,
  }) {
    if (status == null) {
      return base.copyWith(
        embeddedNodeDataPath: _safeDataPathForChainId(chainId),
        embeddedChainConfig: const EmbeddedNodeChainConfig(),
        clearEffectiveEmbeddedGenesisPath: true,
        isEmbeddedGenesisAutoDetected: false,
        clearEmbeddedNodeConfigError: true,
        embeddedExternalConfig: const EmbeddedNodeExternalConfigInfo(),
      );
    }
    return base.copyWith(
      embeddedNodeDataPath: status.dataPath,
      embeddedChainConfig: status.config,
      effectiveEmbeddedGenesisPath: status.effectiveGenesisFilePath,
      clearEffectiveEmbeddedGenesisPath:
          status.effectiveGenesisFilePath == null,
      isEmbeddedGenesisAutoDetected: status.isGenesisAutoDetected,
      embeddedNodeConfigError: status.configError,
      clearEmbeddedNodeConfigError: status.configError == null,
      embeddedExternalConfig: status.externalConfig,
    );
  }

  Future<void> _flushPendingHtlcResetIfNeeded({
    required int chainId,
    required void Function() onHtlcSyncStopped,
  }) async {
    final int requiredGeneration = _repository.getHtlcWipeGeneration(chainId);
    if (requiredGeneration <= 0) {
      return;
    }
    try {
      final bool pending = await _repository.isHtlcCheckpointResetPending(
        chainId: chainId,
      );
      if (!pending) {
        return;
      }
      final bool wasRunning = await _repository.stopHtlcSwapSync();
      if (wasRunning) {
        onHtlcSyncStopped();
      }
      await _repository.resetLastCheckedHtlcBlockHeight(
        chainId: chainId,
        wipeGeneration: requiredGeneration,
      );
    } on Object catch (resetError, resetStackTrace) {
      addError(resetError, resetStackTrace);
      throw LocalizedSyriusException(
        SyriusErrorCode.embeddedNodeHtlcCheckpointResetFailed,
        arguments: <String, Object>{'chainId': chainId},
      );
    }
  }

  /// Whether [node] is a built-in default node.
  bool isDefaultNode(String node) => _repository.isDefaultNode(node);

  /// Whether [node] is a community node.
  bool isCommunityNode(String node) => _repository.isCommunityNode(node);

  /// Re-inspects live embedded node chain status for [chainId] (defaulting to
  /// [NodeManagementState.clientChainId]) from the repository.
  EmbeddedNodeChainStatus? inspectLiveEmbeddedChainStatus({int? chainId}) =>
      _safeGetEmbeddedChainStatus(chainId ?? state.clientChainId);

  FutureOr<void> _onChainIdLoaded(
    NodeManagementChainIdLoaded event,
    Emitter<NodeManagementState> emit,
  ) async {
    if (_nodeSwitchInFlight || state.isDisconnected) {
      return;
    }
    final String confirmedNodeAtStart = state.confirmedNode;
    final String currentNodeAtStart = _repository.getCurrentNode(
      fallback: confirmedNodeAtStart,
    );
    final int confirmedNonceAtStart = state.nodeConfirmedNonce;
    final int connectionEpochAtStart = _nodeConnectionEpoch;
    final int wsGenerationAtStart = NodeUtils.webSocketSessionGeneration;
    final int? nodeChainId;
    try {
      nodeChainId = await _repository.getNodeChainId();
    } on Object catch (_) {
      return;
    }
    if (nodeChainId == null) {
      return;
    }
    if (_nodeSwitchInFlight ||
        state.isDisconnected ||
        _nodeConnectionEpoch != connectionEpochAtStart ||
        state.confirmedNode != confirmedNodeAtStart ||
        _repository.getCurrentNode(fallback: state.confirmedNode) !=
            currentNodeAtStart ||
        state.nodeConfirmedNonce != confirmedNonceAtStart ||
        NodeUtils.webSocketSessionGeneration != wsGenerationAtStart) {
      return;
    }
    NodeUtils.setConnectedNodeChainId(nodeChainId);
    emit(state.copyWith(connectedNodeChainId: nodeChainId));
  }

  void _onConnectedChainIdSynced(
    NodeManagementConnectedChainIdSynced event,
    Emitter<NodeManagementState> emit,
  ) {
    if (_nodeSwitchInFlight) {
      return;
    }
    if (state.isNodeOperationInProgress) {
      _deferredConnectedChainId = event.chainId;
      return;
    }
    _deferredConnectedChainId = null;
    if (state.connectedNodeChainId == event.chainId) {
      return;
    }
    emit(state.copyWith(connectedNodeChainId: event.chainId));
  }

  void _onNodeSelected(
    NodeManagementNodeSelected event,
    Emitter<NodeManagementState> emit,
  ) {
    emit(state.copyWith(selectedNode: event.node));
  }

  FutureOr<void> _onConfirmNodeRequested(
    NodeManagementConfirmNodeRequested event,
    Emitter<NodeManagementState> emit,
  ) async {
    final int? operationId = _tryAcquireNodeConnectionOperation(
      isNodeSwitch: true,
    );
    if (operationId == null) {
      return;
    }
    final String targetNode = state.selectedNode;
    final String previousNode = _repository.getCurrentNode(
      fallback: state.confirmedNode,
    );
    bool connectedToTarget = false;
    bool previousConnectionTornDown = false;

    emit(
      state.copyWith(isConfirmingNode: true, clearPendingChainIdMismatch: true),
    );

    try {
      await _awaitPendingExternalConfigApproval();
      final bool embeddedStopFinished =
          await _waitForPendingEmbeddedStopIfNeeded(targetNode);
      if (!embeddedStopFinished) {
        throw SyriusException(event.connectionUnavailableMessage);
      }

      if (_checkChainIdMismatch && targetNode != previousNode) {
        final NodeChainProbeResult probe = await _repository.probeNodeChainId(
          targetNode,
        );
        if (probe.supported) {
          if (!probe.reachable) {
            throw SyriusException(event.connectionUnavailableMessage);
          }
          final int? probedChainId = probe.chainId;
          if (probedChainId != null && probedChainId != state.clientChainId) {
            emit(
              state.copyWith(
                isConfirmingNode: false,
                pendingChainIdMismatch: NodeChainIdMismatchPrompt(
                  node: targetNode,
                  previousNode: previousNode,
                  nodeChainId: probedChainId,
                  clientChainId: state.clientChainId,
                  successTitle: event.successTitle,
                  successDetails: event.successDetails,
                  connectedToTarget: false,
                ),
              ),
            );
            return;
          }
        }
      }

      previousConnectionTornDown = true;
      final bool connected = await _repository.connectToNode(targetNode);
      if (!connected) {
        throw SyriusException(event.connectionUnavailableMessage);
      }
      connectedToTarget = true;

      int? verifiedChainId;
      if (_checkChainIdMismatch || _resetHtlcBlockHeightOnChange) {
        verifiedChainId = await _repository.getFrontierChainId();
        if (_checkChainIdMismatch && verifiedChainId != state.clientChainId) {
          emit(
            state.copyWith(
              isConfirmingNode: false,
              pendingChainIdMismatch: NodeChainIdMismatchPrompt(
                node: targetNode,
                previousNode: previousNode,
                nodeChainId: verifiedChainId,
                clientChainId: state.clientChainId,
                successTitle: event.successTitle,
                successDetails: event.successDetails,
              ),
            ),
          );
          return;
        }
      }

      await _finalizeNodeSwitch(
        emit: emit,
        operationId: operationId,
        targetNode: targetNode,
        verifiedChainId: verifiedChainId,
        successTitle: event.successTitle,
        successDetails: event.successDetails,
        connectionFailedTitle: event.connectionFailedTitle,
      );
    } on Object catch (error, stackTrace) {
      addError(error, stackTrace);
      await _recoverAfterPreCommitFailure(
        emit: emit,
        operationId: operationId,
        previousNode: previousNode,
        targetNode: targetNode,
        connectedToTarget: connectedToTarget,
        previousConnectionTornDown: previousConnectionTornDown,
        connectionFailedTitle: event.connectionFailedTitle,
        connectionUnavailableMessage: event.connectionUnavailableMessage,
      );
      await _safeReportError(error, event.connectionFailedTitle);
    } finally {
      _releaseNodeConnectionOperation(operationId);
    }
  }

  FutureOr<void> _onChainIdMismatchResolved(
    NodeManagementChainIdMismatchResolved event,
    Emitter<NodeManagementState> emit,
  ) async {
    final NodeChainIdMismatchPrompt? prompt = state.pendingChainIdMismatch;
    if (prompt == null) {
      return;
    }
    final int? operationId = _tryAcquireNodeConnectionOperation(
      isNodeSwitch: true,
    );
    if (operationId == null) {
      return;
    }

    try {
      if (event.proceed) {
        bool connectedToTarget =
            prompt.connectedToTarget &&
            !prompt.reconnectFailed &&
            !state.isDisconnected &&
            _repository.isConnectedToNode(prompt.node);
        bool previousConnectionTornDown = false;
        emit(state.copyWith(isConfirmingNode: true));
        try {
          if (!connectedToTarget) {
            final bool embeddedStopFinished =
                await _waitForPendingEmbeddedStopIfNeeded(prompt.node);
            if (!embeddedStopFinished) {
              throw SyriusException(
                event.connectionUnavailableMessage ??
                    event.connectionFailedTitle,
              );
            }
            previousConnectionTornDown = true;
            final bool connected = prompt.node == kEmbeddedNode
                ? await _repository.connectToNode(
                    prompt.node,
                    allowChainMismatchReuse: true,
                    approvedMismatchChainId: prompt.nodeChainId,
                  )
                : await _repository.connectToNode(prompt.node);
            if (!connected) {
              throw SyriusException(
                event.connectionUnavailableMessage ??
                    event.connectionFailedTitle,
              );
            }
            connectedToTarget = true;
          }
          // Always re-read the live frontier chain ID before committing so we
          // never commit a stale chain ID if the endpoint changed while the
          // warning was open.
          final int verifiedChainId = await _repository.getFrontierChainId();
          if (_checkChainIdMismatch &&
              verifiedChainId != state.clientChainId &&
              verifiedChainId != prompt.nodeChainId) {
            final bool retainsLocalhostPrevious =
                NodeUtils.resolveWebSocketUrl(prompt.previousNode) ==
                    kLocalhostDefaultNodeUrl &&
                !previousConnectionTornDown &&
                !NodeUtils.isStandaloneLocalhostChainAccepted(
                  verifiedChainId,
                  clientChainId: state.clientChainId,
                );
            if (NodeUtils.resolveWebSocketUrl(prompt.node) ==
                    kLocalhostDefaultNodeUrl &&
                !retainsLocalhostPrevious) {
              await NodeUtils.clearAcceptedStandaloneLocalhostChainId();
            }
            emit(
              state.copyWith(
                isConfirmingNode: false,
                isDisconnected: false,
                pendingChainIdMismatch: NodeChainIdMismatchPrompt(
                  node: prompt.node,
                  previousNode: prompt.previousNode,
                  nodeChainId: verifiedChainId,
                  clientChainId: state.clientChainId,
                  successTitle: prompt.successTitle,
                  successDetails: prompt.successDetails,
                ),
              ),
            );
            return;
          }
          if (NodeUtils.resolveWebSocketUrl(prompt.node) ==
                  kLocalhostDefaultNodeUrl &&
              verifiedChainId != state.clientChainId) {
            await NodeUtils.setAcceptedStandaloneLocalhostChainId(
              verifiedChainId,
              clientChainId: state.clientChainId,
            );
          }
          await _finalizeNodeSwitch(
            emit: emit,
            operationId: operationId,
            targetNode: prompt.node,
            verifiedChainId: verifiedChainId,
            successTitle: prompt.successTitle,
            successDetails: prompt.successDetails,
            connectionFailedTitle: event.connectionFailedTitle,
          );
        } on Object catch (error, stackTrace) {
          addError(error, stackTrace);
          if (NodeUtils.resolveWebSocketUrl(prompt.node) ==
                  kLocalhostDefaultNodeUrl &&
              NodeUtils.resolveWebSocketUrl(prompt.previousNode) !=
                  kLocalhostDefaultNodeUrl) {
            try {
              await NodeUtils.clearAcceptedStandaloneLocalhostChainId();
            } on Object catch (clearError, clearStackTrace) {
              addError(clearError, clearStackTrace);
            }
          }
          await _recoverAfterPreCommitFailure(
            emit: emit,
            operationId: operationId,
            previousNode: prompt.previousNode,
            targetNode: prompt.node,
            connectedToTarget: connectedToTarget,
            previousConnectionTornDown: previousConnectionTornDown,
            connectionFailedTitle: event.connectionFailedTitle,
            connectionUnavailableMessage:
                event.connectionUnavailableMessage ??
                event.connectionFailedTitle,
          );
          await _safeReportError(error, event.connectionFailedTitle);
        }
        return;
      }

      final String previousNode = prompt.previousNode;
      final bool retainsSameLocalhostEndpoint =
          NodeUtils.resolveWebSocketUrl(previousNode) ==
          kLocalhostDefaultNodeUrl;
      if (NodeUtils.resolveWebSocketUrl(prompt.node) ==
              kLocalhostDefaultNodeUrl &&
          !retainsSameLocalhostEndpoint) {
        await NodeUtils.clearAcceptedStandaloneLocalhostChainId();
      }
      if (!prompt.connectedToTarget &&
          !prompt.reconnectFailed &&
          !state.isDisconnected &&
          _repository.isConnectedToNode(previousNode)) {
        emit(
          state.copyWith(
            isConfirmingNode: false,
            isDisconnected: false,
            selectedNode: previousNode,
            clearPendingChainIdMismatch: true,
          ),
        );
        return;
      }

      emit(state.copyWith(isConfirmingNode: true));
      try {
        // Close candidate WebSocket while running so a failed dial cannot
        // retain the unconfirmed candidate RPC client.
        _repository.disconnectFromNode();
        if (prompt.connectedToTarget &&
            prompt.node == kEmbeddedNode &&
            previousNode != kEmbeddedNode) {
          await _safeStopEmbeddedNode();
        }
        final bool embeddedStopFinished =
            await _waitForPendingEmbeddedStopIfNeeded(previousNode);
        if (!embeddedStopFinished) {
          throw SyriusException(
            event.connectionUnavailableMessage ?? event.connectionFailedTitle,
          );
        }
        final bool reconnected = await _repository.connectToNode(previousNode);
        if (!reconnected) {
          throw SyriusException(
            event.connectionUnavailableMessage ?? event.connectionFailedTitle,
          );
        }
        final int restoredChainId = await _repository.getFrontierChainId();
        emit(
          state.copyWith(
            isConfirmingNode: false,
            isDisconnected: false,
            selectedNode: previousNode,
            connectedNodeChainId: restoredChainId,
            clearPendingChainIdMismatch: true,
          ),
        );
        NodeUtils.setConnectedNodeChainId(restoredChainId);
      } on Object catch (error, stackTrace) {
        addError(error, stackTrace);
        _repository.disconnectFromNode();
        emit(
          state.copyWith(
            isConfirmingNode: false,
            isDisconnected: true,
            pendingChainIdMismatch: prompt.copyWith(reconnectFailed: true),
          ),
        );
        _releaseNodeConnectionOperation(operationId);
        await _safeReportError(error, event.connectionFailedTitle);
      }
    } finally {
      _releaseNodeConnectionOperation(operationId);
    }
  }

  Future<void> _finalizeNodeSwitch({
    required Emitter<NodeManagementState> emit,
    required int operationId,
    required String targetNode,
    required int? verifiedChainId,
    required String successTitle,
    required String successDetails,
    required String connectionFailedTitle,
  }) async {
    // Pre-commit phase: any failure throws back to caller for rollback.
    int? resolvedChainId = verifiedChainId;
    if (_resetHtlcBlockHeightOnChange) {
      final int chainId =
          resolvedChainId ?? await _repository.getFrontierChainId();
      resolvedChainId = chainId;
      final int requiredGeneration = _repository.getHtlcWipeGeneration(chainId);
      if (requiredGeneration > 0) {
        final bool wasRunning = await _repository.stopHtlcSwapSync();
        try {
          await _repository.resetLastCheckedHtlcBlockHeight(
            chainId: chainId,
            wipeGeneration: requiredGeneration,
          );
        } finally {
          if (wasRunning) {
            _repository.startHtlcSwapSync();
          }
        }
      } else {
        await _repository.resetLastCheckedHtlcBlockHeight(chainId: chainId);
      }
    }
    await _repository.saveSelectedNode(
      targetNode,
      verifiedChainId: resolvedChainId,
    );

    // Commit boundary crossed: update live state, release the connection
    // operation guard before awaiting post-commit cleanup and notification
    // delivery, and never roll back on post-commit failures.
    emit(
      state.copyWith(
        isConfirmingNode: false,
        isDisconnected: false,
        confirmedNode: targetNode,
        selectedNode: targetNode,
        connectedNodeChainId: resolvedChainId ?? state.connectedNodeChainId,
        nodes: _repository.getAvailableNodes(),
        clearPendingChainIdMismatch: true,
        nodeConfirmedNonce: state.nodeConfirmedNonce + 1,
      ),
    );
    if (resolvedChainId != null) {
      NodeUtils.setConnectedNodeChainId(resolvedChainId);
    }
    _releaseNodeConnectionOperation(operationId);

    if (targetNode != kEmbeddedNode) {
      await _safeStopEmbeddedNode();
    }

    try {
      await _repository.addNotification(
        WalletNotification(
          title: successTitle,
          timestamp: DateTime.now().millisecondsSinceEpoch,
          details: successDetails,
          type: NotificationType.changedNode,
        ),
      );
    } on Object catch (error, stackTrace) {
      addError(error, stackTrace);
      await _safeReportError(error, connectionFailedTitle);
    }
  }

  Future<void> _recoverAfterPreCommitFailure({
    required Emitter<NodeManagementState> emit,
    required int operationId,
    required String previousNode,
    required String targetNode,
    required bool connectedToTarget,
    required bool previousConnectionTornDown,
    required String connectionFailedTitle,
    required String connectionUnavailableMessage,
    bool isRestartOperation = false,
    int? embeddedChainId,
    EmbeddedNodeChainStatus? embeddedStatus,
  }) async {
    NodeManagementState withEmbeddedStatus(NodeManagementState nextState) {
      if (embeddedChainId == null) {
        return nextState;
      }
      return _applyEmbeddedStatus(
        nextState,
        chainId: embeddedChainId,
        status: embeddedStatus,
      );
    }

    if ((previousConnectionTornDown || connectedToTarget) &&
        targetNode != previousNode) {
      try {
        _repository.disconnectFromNode();
        if (targetNode == kEmbeddedNode) {
          await _safeStopEmbeddedNode();
        }
        final bool embeddedStopFinished =
            await _waitForPendingEmbeddedStopIfNeeded(previousNode);
        if (!embeddedStopFinished) {
          throw SyriusException(connectionUnavailableMessage);
        }
        final bool restored = await _repository.connectToNode(previousNode);
        if (!restored) {
          throw SyriusException(connectionUnavailableMessage);
        }
        final int restoredChainId = await _repository.getFrontierChainId();
        emit(
          withEmbeddedStatus(
            state.copyWith(
              isConfirmingNode: false,
              isRestartingEmbeddedNode:
                  !isRestartOperation && state.isRestartingEmbeddedNode,
              isDisconnected: false,
              selectedNode: previousNode,
              connectedNodeChainId: restoredChainId,
              clearPendingChainIdMismatch: !isRestartOperation,
            ),
          ),
        );
        NodeUtils.setConnectedNodeChainId(restoredChainId);
        _releaseNodeConnectionOperation(operationId);
        return;
      } on Object catch (restoreError, restoreStackTrace) {
        addError(restoreError, restoreStackTrace);
        _repository.disconnectFromNode();
        emit(
          withEmbeddedStatus(
            state.copyWith(
              isConfirmingNode: false,
              isRestartingEmbeddedNode:
                  !isRestartOperation && state.isRestartingEmbeddedNode,
              isDisconnected: true,
              selectedNode: previousNode,
              clearPendingChainIdMismatch: !isRestartOperation,
              nodeConfirmedNonce: isRestartOperation
                  ? state.nodeConfirmedNonce + 1
                  : state.nodeConfirmedNonce,
            ),
          ),
        );
        _releaseNodeConnectionOperation(operationId);
        await _safeReportError(restoreError, connectionFailedTitle);
        return;
      }
    }

    emit(
      withEmbeddedStatus(
        state.copyWith(
          isConfirmingNode: false,
          isRestartingEmbeddedNode:
              !isRestartOperation && state.isRestartingEmbeddedNode,
          selectedNode: previousNode,
          clearPendingChainIdMismatch: !isRestartOperation,
        ),
      ),
    );
    _releaseNodeConnectionOperation(operationId);
  }

  FutureOr<void> _onAddNodeRequested(
    NodeManagementAddNodeRequested event,
    Emitter<NodeManagementState> emit,
  ) async {
    final List<String> existingNodes = _repository.getAvailableNodes();
    if (existingNodes.contains(event.node)) {
      await _repository.reportError(
        event.duplicateDetails,
        event.duplicateTitle,
      );
      return;
    }

    emit(state.copyWith(isAddingNode: true));
    try {
      await _repository.addCustomNode(event.node);
      await _repository.addNotification(
        WalletNotification(
          title: event.successTitle,
          timestamp: DateTime.now().millisecondsSinceEpoch,
          details: event.successDetails,
          type: NotificationType.changedNode,
        ),
      );
      emit(
        state.copyWith(
          isAddingNode: false,
          nodes: _repository.getAvailableNodes(),
          nodeAddedNonce: state.nodeAddedNonce + 1,
        ),
      );
    } on Object catch (error, stackTrace) {
      addError(error, stackTrace);
      emit(state.copyWith(isAddingNode: false));
      await _repository.reportError(error, event.errorTitle);
    }
  }

  FutureOr<void> _onEditNodeRequested(
    NodeManagementEditNodeRequested event,
    Emitter<NodeManagementState> emit,
  ) async {
    final String newNode = event.newNode;
    if (newNode.isEmpty) {
      emit(
        state.copyWith(
          editNodeError: event.emptyErrorMessage,
          editNodeErrorTarget: event.oldNode,
        ),
      );
      return;
    }
    if (newNode.length > kAddressLabelMaxLength) {
      emit(
        state.copyWith(
          editNodeError: event.tooLongErrorMessage,
          editNodeErrorTarget: event.oldNode,
        ),
      );
      return;
    }
    if (_repository.getAvailableNodes().contains(newNode)) {
      emit(
        state.copyWith(
          editNodeError: event.duplicateErrorMessage,
          editNodeErrorTarget: event.oldNode,
        ),
      );
      return;
    }

    emit(state.copyWith(editingNode: event.oldNode, clearEditNodeError: true));
    try {
      await _repository.updateCustomNode(
        oldNode: event.oldNode,
        newNode: newNode,
      );
      final String updatedSelected = state.selectedNode == event.oldNode
          ? newNode
          : state.selectedNode;
      emit(
        state.copyWith(
          nodes: _repository.getAvailableNodes(),
          selectedNode: updatedSelected,
          clearEditingNode: true,
          clearEditNodeError: true,
          nodeEditedNonce: state.nodeEditedNonce + 1,
        ),
      );
    } on Object catch (error, stackTrace) {
      addError(error, stackTrace);
      emit(state.copyWith(clearEditingNode: true));
      await _repository.reportError(error, event.errorTitle);
    }
  }

  FutureOr<void> _onDeleteNodeRequested(
    NodeManagementDeleteNodeRequested event,
    Emitter<NodeManagementState> emit,
  ) async {
    try {
      await _repository.deleteCustomNode(event.node);
      final List<String> updatedNodes = _repository.getAvailableNodes();
      final String updatedSelected = state.selectedNode == event.node
          ? state.confirmedNode
          : state.selectedNode;
      emit(state.copyWith(nodes: updatedNodes, selectedNode: updatedSelected));
    } on Object catch (error, stackTrace) {
      addError(error, stackTrace);
      await _repository.reportError(error, event.errorTitle);
    }
  }

  FutureOr<void> _onChainIdChanged(
    NodeManagementChainIdChanged event,
    Emitter<NodeManagementState> emit,
  ) async {
    final bool wasOnEmbeddedNode = state.confirmedNode == kEmbeddedNode;
    final bool embeddedRunningAtStart =
        _repository.isEmbeddedNodeRunning() ?? kEmbeddedNodeRunning;
    final bool hasBackgroundEmbeddedStop =
        _pendingEmbeddedStop != null || NodeUtils.isEmbeddedNodeStopPending;
    final bool followingLiveStandaloneLocalhost =
        wasOnEmbeddedNode &&
        !embeddedRunningAtStart &&
        !hasBackgroundEmbeddedStop &&
        !state.isDisconnected &&
        state.connectedNodeChainId == event.newChainId &&
        _repository.isWebSocketConnected() &&
        _repository.isConnectedToNode(kEmbeddedNode);
    final bool touchesEmbeddedConnection =
        wasOnEmbeddedNode && !followingLiveStandaloneLocalhost;
    final int? operationId = _tryAcquireNodeConnectionOperation(
      isNodeSwitch: touchesEmbeddedConnection,
    );
    if (operationId == null) {
      return;
    }
    final NodeConnectionSnapshot liveSnapshotAtStart =
        NodeUtils.connectionStateListenable.value;
    bool restartHtlcSync = false;

    void restoreHtlcSyncIfNeeded() {
      if (restartHtlcSync) {
        restartHtlcSync = false;
        _repository.startHtlcSwapSync();
      }
    }

    emit(state.copyWith(isConfirmingChainId: true));
    try {
      await _awaitPendingExternalConfigApproval();
      try {
        await _repository.saveClientChainId(event.newChainId);
      } on Object catch (error, stackTrace) {
        addError(error, stackTrace);
        final int reconciledChainId = touchesEmbeddedConnection
            ? state.connectedNodeChainId
            : _reconcileDeferredConnectedChainId(
                liveSnapshotAtStart: liveSnapshotAtStart,
                fallback: state.connectedNodeChainId,
              );
        emit(
          state.copyWith(
            isConfirmingChainId: false,
            connectedNodeChainId: reconciledChainId,
          ),
        );
        _releaseNodeConnectionOperation(operationId);
        await _safeReportError(error, event.errorTitle);
        return;
      }

      final int savedChainId = _repository.getClientChainId();
      final EmbeddedNodeChainStatus? nextStatus = _safeGetEmbeddedChainStatus(
        savedChainId,
      );
      final bool embeddedRunning =
          _repository.isEmbeddedNodeRunning() ?? kEmbeddedNodeRunning;

      int nextConnectedNodeChainId = state.connectedNodeChainId;
      bool nextDisconnected = state.isDisconnected;
      bool bumpConfirmedNonce = false;
      bool clearPendingMismatch = false;
      Object? embeddedRestartError;

      if (touchesEmbeddedConnection) {
        _repository.disconnectFromNode();
        bool stoppedCleanly = false;
        try {
          await _stopEmbeddedNodeStrictly();
          if (NodeUtils.isEmbeddedNodeStopPending) {
            throw LocalizedSyriusException(
              SyriusErrorCode.embeddedNodeStillStopping,
            );
          }
          stoppedCleanly = true;
        } on Object catch (error, stackTrace) {
          addError(error, stackTrace);
          nextDisconnected = true;
          embeddedRestartError = error;
        }

        if (stoppedCleanly) {
          final bool readyToLaunch = nextStatus != null
              ? nextStatus.isReadyToLaunch
              : savedChainId == kChainIdDefaultValue;
          if (readyToLaunch) {
            bool connectedToEmbedded = false;
            try {
              await _flushPendingHtlcResetIfNeeded(
                chainId: savedChainId,
                onHtlcSyncStopped: () {
                  restartHtlcSync = true;
                },
              );
              final bool connected = await _repository.connectToNode(
                kEmbeddedNode,
                requireBundledLaunch: true,
              );
              if (!connected) {
                nextDisconnected = true;
                embeddedRestartError = SyriusException(
                  event.connectionUnavailableMessage ?? event.errorTitle,
                );
              } else {
                connectedToEmbedded = true;
                final int liveChainId = await _verifyEmbeddedLiveChainId(
                  expectedChainId: savedChainId,
                );
                if (_resetHtlcBlockHeightOnChange) {
                  await _repository.resetLastCheckedHtlcBlockHeight(
                    chainId: savedChainId,
                  );
                }
                await _repository.saveSelectedNode(
                  kEmbeddedNode,
                  verifiedChainId: liveChainId,
                );
                nextConnectedNodeChainId = liveChainId;
                nextDisconnected = false;
                bumpConfirmedNonce = true;
                clearPendingMismatch = true;
                NodeUtils.setConnectedNodeChainId(liveChainId);
              }
            } on Object catch (error, stackTrace) {
              addError(error, stackTrace);
              if (connectedToEmbedded) {
                _repository.disconnectFromNode();
                await _safeStopEmbeddedNode();
              }
              nextDisconnected = true;
              embeddedRestartError = error;
            } finally {
              restoreHtlcSyncIfNeeded();
            }
          } else {
            nextDisconnected = true;
            embeddedRestartError = nextStatus?.configError;
          }
        }
      } else {
        final int reconciledBeforeRpc = _reconcileDeferredConnectedChainId(
          liveSnapshotAtStart: liveSnapshotAtStart,
          fallback: state.connectedNodeChainId,
        );
        nextConnectedNodeChainId = reconciledBeforeRpc;
        if (followingLiveStandaloneLocalhost) {
          final bool stillConnected =
              _repository.isWebSocketConnected() &&
              _repository.isConnectedToNode(kEmbeddedNode);
          if (!stillConnected) {
            nextDisconnected = true;
          } else {
            final NodeConnectionSnapshot liveSnapshotBeforeRpc =
                NodeUtils.connectionStateListenable.value;
            int? liveChainId;
            try {
              liveChainId = await _repository.getNodeChainId();
            } on Object {
              liveChainId = null;
            }
            final bool stillConnectedAfterRpc =
                _repository.isWebSocketConnected() &&
                _repository.isConnectedToNode(kEmbeddedNode);
            final int reconciledAfterRpc = _reconcileDeferredConnectedChainId(
              liveSnapshotAtStart: liveSnapshotBeforeRpc,
              fallback: liveChainId ?? reconciledBeforeRpc,
            );
            if (!stillConnectedAfterRpc) {
              nextConnectedNodeChainId = reconciledAfterRpc;
              nextDisconnected = true;
            } else {
              final bool preRpcChangedAway =
                  reconciledBeforeRpc != savedChainId;
              final int effectiveLiveChainId =
                  preRpcChangedAway && liveChainId == savedChainId
                  ? reconciledBeforeRpc
                  : reconciledAfterRpc;
              nextConnectedNodeChainId = effectiveLiveChainId;
              if (liveChainId == savedChainId &&
                  effectiveLiveChainId == savedChainId &&
                  !preRpcChangedAway) {
                NodeUtils.setConnectedNodeChainId(liveChainId);
                try {
                  await NodeUtils.clearAcceptedStandaloneLocalhostChainId();
                  clearPendingMismatch = true;
                } on Object catch (error, stackTrace) {
                  addError(error, stackTrace);
                }
                nextDisconnected =
                    !(_repository.isWebSocketConnected() &&
                        _repository.isConnectedToNode(kEmbeddedNode));
              } else {
                final int? reportedChainId =
                    effectiveLiveChainId != savedChainId
                    ? effectiveLiveChainId
                    : liveChainId;
                if (reportedChainId != null &&
                    reportedChainId != savedChainId &&
                    !NodeUtils.isStandaloneLocalhostChainAccepted(
                      reportedChainId,
                      clientChainId: savedChainId,
                    )) {
                  _repository.disconnectFromNode();
                  NodeUtils.setConnectedNodeChainId(null);
                  nextDisconnected = true;
                } else if (liveChainId != null &&
                    effectiveLiveChainId == liveChainId) {
                  NodeUtils.setConnectedNodeChainId(liveChainId);
                }
              }
            }
          }
        } else if (embeddedRunning ||
            _pendingEmbeddedStop != null ||
            NodeUtils.isEmbeddedNodeStopPending) {
          await _safeStopEmbeddedNode();
        }
      }

      emit(
        _applyEmbeddedStatus(
          state.copyWith(
            isConfirmingChainId: false,
            clientChainId: savedChainId,
            connectedNodeChainId: nextConnectedNodeChainId,
            isDisconnected: nextDisconnected,
            clearPendingChainIdMismatch: clearPendingMismatch,
            chainIdChangedNonce: state.chainIdChangedNonce + 1,
            nodeConfirmedNonce: bumpConfirmedNonce
                ? state.nodeConfirmedNonce + 1
                : state.nodeConfirmedNonce,
          ),
          chainId: savedChainId,
          status: nextStatus,
        ),
      );
      NodeUtils.notifyNodeStateChanged();
      _releaseNodeConnectionOperation(operationId);

      try {
        await _repository.notifyClientChainIdChanged(event.newChainId);
        await _repository.addNotification(
          WalletNotification(
            title: event.successTitle,
            timestamp: DateTime.now().millisecondsSinceEpoch,
            details: event.successDetails,
            type: NotificationType.changedNode,
          ),
        );
      } on Object catch (error, stackTrace) {
        addError(error, stackTrace);
        await _safeReportError(error, event.errorTitle);
      }

      if (embeddedRestartError != null) {
        await _safeReportError(embeddedRestartError, event.errorTitle);
      }
    } finally {
      restoreHtlcSyncIfNeeded();
      if (_activeNodeConnectionOperationId == operationId &&
          state.isConfirmingChainId) {
        emit(state.copyWith(isConfirmingChainId: false));
      }
      _releaseNodeConnectionOperation(operationId);
    }
  }

  FutureOr<void> _onWipeEmbeddedNodeRequested(
    NodeManagementWipeEmbeddedNodeRequested event,
    Emitter<NodeManagementState> emit,
  ) async {
    final int? operationId = _tryAcquireNodeConnectionOperation();
    if (operationId == null) {
      return;
    }
    final int chainId = state.clientChainId;
    if (event.chainId != chainId) {
      _releaseNodeConnectionOperation(operationId);
      await _safeReportError(
        LocalizedSyriusException(
          SyriusErrorCode.embeddedNodeWipeChainMismatch,
          arguments: <String, Object>{
            'expectedChainId': event.chainId,
            'actualChainId': chainId,
          },
        ),
        event.errorTitle,
      );
      return;
    }

    final NodeConnectionSnapshot liveSnapshotAtStart =
        NodeUtils.connectionStateListenable.value;
    final bool wasOnEmbeddedNode = state.confirmedNode == kEmbeddedNode;
    final EmbeddedNodeChainStatus? preWipeStatus = _safeGetEmbeddedChainStatus(
      chainId,
    );
    final String? customChainOneDataPath = chainId == kChainIdDefaultValue
        ? preWipeStatus?.externalConfig.customDataPath
        : null;
    if (customChainOneDataPath != null && customChainOneDataPath.isNotEmpty) {
      _releaseNodeConnectionOperation(operationId);
      await _safeReportError(
        LocalizedSyriusException(
          SyriusErrorCode.embeddedNodeCustomDataPathWipeBlocked,
          arguments: <String, Object>{'path': customChainOneDataPath},
        ),
        event.errorTitle,
      );
      return;
    }
    final bool canStartEmbeddedBeforeWipe = preWipeStatus != null
        ? preWipeStatus.isReadyToLaunch
        : chainId == kChainIdDefaultValue;
    final bool shouldRestartEmbedded =
        event.restartAfterWipe && wasOnEmbeddedNode;
    final bool blockedRestartOnRemote =
        !wasOnEmbeddedNode &&
        event.restartAfterWipe &&
        !canStartEmbeddedBeforeWipe;

    if (wasOnEmbeddedNode) {
      _promoteToNodeSwitch();
    }

    bool connectionTornDown = false;
    bool connectedToEmbedded = false;
    bool restartHtlcSync = false;
    EmbeddedNodeChainStatus? latestInspectedStatus = preWipeStatus;

    void restoreHtlcSyncIfNeeded() {
      if (restartHtlcSync) {
        restartHtlcSync = false;
        _repository.startHtlcSwapSync();
      }
    }

    emit(state.copyWith(isWipingEmbeddedNode: true));
    try {
      await _awaitPendingExternalConfigApproval();
      final EmbeddedNodeChainStatus? freshStatus = _safeGetEmbeddedChainStatus(
        chainId,
      );
      if (freshStatus != null) {
        latestInspectedStatus = freshStatus;
      }
      if (chainId == kChainIdDefaultValue) {
        final String? freshCustomDataPath =
            freshStatus?.externalConfig.customDataPath;
        if (freshCustomDataPath != null && freshCustomDataPath.isNotEmpty) {
          throw LocalizedSyriusException(
            SyriusErrorCode.embeddedNodeCustomDataPathWipeBlocked,
            arguments: <String, Object>{'path': freshCustomDataPath},
          );
        }
      }
      final bool freshCanStartEmbedded = freshStatus != null
          ? freshStatus.isReadyToLaunch
          : canStartEmbeddedBeforeWipe;
      final bool willRewriteConfigOnRestart =
          shouldRestartEmbedded &&
          freshCanStartEmbedded &&
          _willTargetChainRewriteConfigForStatus(
            chainId: chainId,
            status: freshStatus,
          );
      if (willRewriteConfigOnRestart &&
          (freshStatus?.externalConfig.requiresConfirmationBeforeRewrite ??
              false)) {
        throw LocalizedSyriusException(
          SyriusErrorCode.embeddedNodeExternalConfigProtected,
          arguments: <String, Object>{'path': _safeConfigPathForError()},
        );
      }
      if (shouldRestartEmbedded && !freshCanStartEmbedded) {
        throw freshStatus?.configError ??
            preWipeStatus?.configError ??
            EmbeddedNodeGenesisRequiredException(
              chainId: chainId,
              defaultGenesisPath: _safeDefaultGenesisPathForChainId(chainId),
            );
      }
      if (wasOnEmbeddedNode) {
        connectionTornDown = true;
        _repository.disconnectFromNode();
      }
      await _stopEmbeddedNodeStrictly();
      if (NodeUtils.isEmbeddedNodeStopPending) {
        throw LocalizedSyriusException(
          SyriusErrorCode.embeddedNodeStillStopping,
        );
      }
      // Drain HTLC sync and persist the incremented wipe generation BEFORE
      // deleting any chain sync data so crashes or partial wipes never leave
      // any wallet scanning from a stale HTLC checkpoint.
      restartHtlcSync = await _repository.stopHtlcSwapSync();
      final int wipeGeneration = await _repository.incrementHtlcWipeGeneration(
        chainId: chainId,
      );
      await _repository.wipeEmbeddedNodeChainData(
        chainId: chainId,
        disconnectActiveWebSocket: wasOnEmbeddedNode,
      );
      try {
        await _repository.resetLastCheckedHtlcBlockHeight(
          chainId: chainId,
          wipeGeneration: wipeGeneration,
        );
      } on Object catch (resetError, resetStackTrace) {
        addError(resetError, resetStackTrace);
        restoreHtlcSyncIfNeeded();
        final EmbeddedNodeChainStatus? status = _safeGetEmbeddedChainStatus(
          chainId,
        );
        final int reconciledChainId = connectionTornDown
            ? state.connectedNodeChainId
            : _reconcileDeferredConnectedChainId(
                liveSnapshotAtStart: liveSnapshotAtStart,
                fallback: state.connectedNodeChainId,
              );
        emit(
          _applyEmbeddedStatus(
            state.copyWith(
              isWipingEmbeddedNode: false,
              isDisconnected:
                  wasOnEmbeddedNode ||
                  connectionTornDown ||
                  state.isDisconnected,
              connectedNodeChainId: reconciledChainId,
              nodeConfirmedNonce: connectionTornDown
                  ? state.nodeConfirmedNonce + 1
                  : state.nodeConfirmedNonce,
            ),
            chainId: chainId,
            status: status,
          ),
        );
        NodeUtils.notifyNodeStateChanged();
        _releaseNodeConnectionOperation(operationId);
        await _safeReportError(
          LocalizedSyriusException(
            SyriusErrorCode.embeddedNodeHtlcCheckpointResetFailed,
            arguments: <String, Object>{'chainId': chainId},
          ),
          event.errorTitle,
        );
        return;
      }

      final EmbeddedNodeChainStatus? status = _safeGetEmbeddedChainStatus(
        chainId,
      );
      final bool canStartEmbedded = status != null
          ? status.isReadyToLaunch
          : chainId == kChainIdDefaultValue;

      int nextConnectedNodeChainId = state.connectedNodeChainId;
      bool nextDisconnected = state.isDisconnected;
      String nextConfirmedNode = state.confirmedNode;
      String nextSelectedNode = state.selectedNode;
      bool bumpConfirmedNonce = wasOnEmbeddedNode;
      bool restartedEmbedded = false;
      Object? blockedRestartError;

      if (shouldRestartEmbedded && canStartEmbedded) {
        final bool connected = await _repository.connectToNode(
          kEmbeddedNode,
          requireBundledLaunch: true,
        );
        if (!connected) {
          throw SyriusException(event.connectionUnavailableMessage);
        }
        connectedToEmbedded = true;
        final int liveChainId = await _verifyEmbeddedLiveChainId(
          expectedChainId: chainId,
        );
        await _repository.saveSelectedNode(
          kEmbeddedNode,
          verifiedChainId: liveChainId,
        );
        nextConnectedNodeChainId = liveChainId;
        nextDisconnected = false;
        nextConfirmedNode = kEmbeddedNode;
        nextSelectedNode = kEmbeddedNode;
        bumpConfirmedNonce = true;
        restartedEmbedded = true;
        NodeUtils.setConnectedNodeChainId(liveChainId);
      } else if (shouldRestartEmbedded && !canStartEmbedded) {
        nextDisconnected = true;
        bumpConfirmedNonce = true;
      } else {
        if (connectionTornDown) {
          nextDisconnected = true;
        } else {
          nextConnectedNodeChainId = _reconcileDeferredConnectedChainId(
            liveSnapshotAtStart: liveSnapshotAtStart,
            fallback: state.connectedNodeChainId,
          );
          if (blockedRestartOnRemote) {
            blockedRestartError =
                status?.configError ??
                preWipeStatus?.configError ??
                EmbeddedNodeGenesisRequiredException(
                  chainId: chainId,
                  defaultGenesisPath: _safeDefaultGenesisPathForChainId(
                    chainId,
                  ),
                );
          }
        }
      }

      restoreHtlcSyncIfNeeded();
      emit(
        _applyEmbeddedStatus(
          state.copyWith(
            isWipingEmbeddedNode: false,
            isDisconnected: nextDisconnected,
            confirmedNode: nextConfirmedNode,
            selectedNode: nextSelectedNode,
            connectedNodeChainId: nextConnectedNodeChainId,
            nodeConfirmedNonce: bumpConfirmedNonce
                ? state.nodeConfirmedNonce + 1
                : state.nodeConfirmedNonce,
          ),
          chainId: chainId,
          status: status,
        ),
      );
      NodeUtils.notifyNodeStateChanged();
      _releaseNodeConnectionOperation(operationId);

      final String notificationTitle = restartedEmbedded
          ? event.successTitle
          : (event.wipedOnlySuccessTitle ??
                resolveAppLocalizations().chainSyncDataWiped(chainId));
      final String notificationDetails = restartedEmbedded
          ? event.successDetails
          : (event.wipedOnlySuccessDetails ?? event.successDetails);

      try {
        await _repository.addNotification(
          WalletNotification(
            title: notificationTitle,
            timestamp: DateTime.now().millisecondsSinceEpoch,
            details: notificationDetails,
            type: NotificationType.changedNode,
          ),
        );
      } on Object catch (notifyError, notifyStackTrace) {
        addError(notifyError, notifyStackTrace);
        await _safeReportError(notifyError, event.errorTitle);
      }

      if (blockedRestartError != null) {
        await _safeReportError(blockedRestartError, event.errorTitle);
      }
    } on Object catch (error, stackTrace) {
      addError(error, stackTrace);
      if (connectedToEmbedded) {
        _repository.disconnectFromNode();
        await _safeStopEmbeddedNode();
      }
      restoreHtlcSyncIfNeeded();
      final EmbeddedNodeChainStatus? status =
          _safeGetEmbeddedChainStatus(chainId) ?? latestInspectedStatus;
      final int reconciledChainId = connectionTornDown
          ? state.connectedNodeChainId
          : _reconcileDeferredConnectedChainId(
              liveSnapshotAtStart: liveSnapshotAtStart,
              fallback: state.connectedNodeChainId,
            );
      emit(
        _applyEmbeddedStatus(
          state.copyWith(
            isWipingEmbeddedNode: false,
            isDisconnected: connectionTornDown || state.isDisconnected,
            connectedNodeChainId: reconciledChainId,
            nodeConfirmedNonce: connectionTornDown
                ? state.nodeConfirmedNonce + 1
                : state.nodeConfirmedNonce,
          ),
          chainId: chainId,
          status: status,
        ),
      );
      if (connectionTornDown) {
        NodeUtils.notifyNodeStateChanged();
      }
      _releaseNodeConnectionOperation(operationId);
      await _safeReportError(error, event.errorTitle);
    } finally {
      restoreHtlcSyncIfNeeded();
      if (_activeNodeConnectionOperationId == operationId &&
          state.isWipingEmbeddedNode) {
        emit(state.copyWith(isWipingEmbeddedNode: false));
      }
      _releaseNodeConnectionOperation(operationId);
    }
  }

  FutureOr<void> _onRestartEmbeddedNodeRequested(
    NodeManagementRestartEmbeddedNodeRequested event,
    Emitter<NodeManagementState> emit,
  ) async {
    final int? operationId = _tryAcquireNodeConnectionOperation(
      isNodeSwitch: true,
    );
    if (operationId == null) {
      return;
    }
    final int chainId = state.clientChainId;
    final String previousNode = _repository.getCurrentNode(
      fallback: state.confirmedNode,
    );
    final bool wasOnRemote = previousNode != kEmbeddedNode;
    bool connectionTornDown = false;
    bool connectedToEmbedded = false;
    bool restartHtlcSync = false;

    void restoreHtlcSyncIfNeeded() {
      if (restartHtlcSync) {
        restartHtlcSync = false;
        _repository.startHtlcSwapSync();
      }
    }

    Future<void> flushPendingHtlcResetIfNeeded() =>
        _flushPendingHtlcResetIfNeeded(
          chainId: chainId,
          onHtlcSyncStopped: () {
            restartHtlcSync = true;
          },
        );

    emit(state.copyWith(isRestartingEmbeddedNode: true));
    try {
      await _awaitPendingExternalConfigApproval();
      final EmbeddedNodeChainStatus? status = _safeGetEmbeddedChainStatus(
        chainId,
      );
      if (status != null && !status.isReadyToLaunch) {
        throw status.configError!;
      }

      if (wasOnRemote) {
        await flushPendingHtlcResetIfNeeded();
      }

      connectionTornDown = true;
      _repository.disconnectFromNode();
      await _stopEmbeddedNodeStrictly();
      if (NodeUtils.isEmbeddedNodeStopPending) {
        throw LocalizedSyriusException(
          SyriusErrorCode.embeddedNodeStillStopping,
        );
      }

      if (!wasOnRemote) {
        await flushPendingHtlcResetIfNeeded();
      }

      final bool connected = await _repository.connectToNode(
        kEmbeddedNode,
        requireBundledLaunch: true,
      );
      if (!connected) {
        throw SyriusException(event.connectionUnavailableMessage);
      }
      connectedToEmbedded = true;
      final int liveChainId = await _verifyEmbeddedLiveChainId(
        expectedChainId: chainId,
      );
      await _repository.saveSelectedNode(
        kEmbeddedNode,
        verifiedChainId: liveChainId,
      );
      NodeUtils.setConnectedNodeChainId(liveChainId);

      restoreHtlcSyncIfNeeded();
      emit(
        _applyEmbeddedStatus(
          state.copyWith(
            isRestartingEmbeddedNode: false,
            isDisconnected: false,
            confirmedNode: kEmbeddedNode,
            selectedNode: kEmbeddedNode,
            connectedNodeChainId: liveChainId,
            clearPendingChainIdMismatch: true,
            nodeConfirmedNonce: state.nodeConfirmedNonce + 1,
          ),
          chainId: chainId,
          status: status,
        ),
      );
      NodeUtils.notifyNodeStateChanged();
      _releaseNodeConnectionOperation(operationId);

      try {
        await _repository.addNotification(
          WalletNotification(
            title: event.successTitle,
            timestamp: DateTime.now().millisecondsSinceEpoch,
            details: event.successDetails,
            type: NotificationType.changedNode,
          ),
        );
      } on Object catch (notifyError, notifyStackTrace) {
        addError(notifyError, notifyStackTrace);
        await _safeReportError(notifyError, event.errorTitle);
      }
    } on Object catch (error, stackTrace) {
      addError(error, stackTrace);
      restoreHtlcSyncIfNeeded();
      final EmbeddedNodeChainStatus? status = _safeGetEmbeddedChainStatus(
        chainId,
      );
      if (wasOnRemote && (connectionTornDown || connectedToEmbedded)) {
        await _recoverAfterPreCommitFailure(
          emit: emit,
          operationId: operationId,
          previousNode: previousNode,
          targetNode: kEmbeddedNode,
          connectedToTarget: connectedToEmbedded,
          previousConnectionTornDown: connectionTornDown,
          connectionFailedTitle: event.errorTitle,
          connectionUnavailableMessage: resolveAppLocalizations()
              .connectionCouldNotBeEstablished(previousNode),
          isRestartOperation: true,
          embeddedChainId: chainId,
          embeddedStatus: status,
        );
        NodeUtils.notifyNodeStateChanged();
        await _safeReportError(error, event.errorTitle);
        return;
      }
      if (connectedToEmbedded) {
        _repository.disconnectFromNode();
        await _safeStopEmbeddedNode();
      }
      emit(
        _applyEmbeddedStatus(
          state.copyWith(
            isRestartingEmbeddedNode: false,
            isDisconnected: connectionTornDown || state.isDisconnected,
            nodeConfirmedNonce: connectionTornDown
                ? state.nodeConfirmedNonce + 1
                : state.nodeConfirmedNonce,
          ),
          chainId: chainId,
          status: status,
        ),
      );
      NodeUtils.notifyNodeStateChanged();
      _releaseNodeConnectionOperation(operationId);
      await _safeReportError(error, event.errorTitle);
    } finally {
      restoreHtlcSyncIfNeeded();
      if (_activeNodeConnectionOperationId == operationId &&
          state.isRestartingEmbeddedNode) {
        emit(state.copyWith(isRestartingEmbeddedNode: false));
      }
      _releaseNodeConnectionOperation(operationId);
    }
  }

  FutureOr<void> _onEmbeddedChainConfigSaved(
    NodeManagementEmbeddedChainConfigSaved event,
    Emitter<NodeManagementState> emit,
  ) async {
    final bool willRestartActiveEmbedded =
        event.restartIfActive &&
        event.chainId == state.clientChainId &&
        state.confirmedNode == kEmbeddedNode;
    final int? operationId = _tryAcquireNodeConnectionOperation(
      isNodeSwitch: willRestartActiveEmbedded,
    );
    if (operationId == null) {
      return;
    }
    final NodeConnectionSnapshot liveSnapshotAtStart =
        NodeUtils.connectionStateListenable.value;
    bool restartHtlcSync = false;

    void restoreHtlcSyncIfNeeded() {
      if (restartHtlcSync) {
        restartHtlcSync = false;
        _repository.startHtlcSwapSync();
      }
    }

    emit(state.copyWith(isSavingEmbeddedChainConfig: true));
    try {
      await _awaitPendingExternalConfigApproval();
      await _repository.saveEmbeddedNodeChainConfig(
        chainId: event.chainId,
        config: event.config,
      );

      final int activeChainId = state.clientChainId;
      final EmbeddedNodeChainStatus? status = _safeGetEmbeddedChainStatus(
        activeChainId,
      );

      int nextConnectedNodeChainId = state.connectedNodeChainId;
      bool nextDisconnected = state.isDisconnected;
      bool bumpConfirmedNonce = false;
      Object? restartError;

      if (willRestartActiveEmbedded) {
        _repository.disconnectFromNode();
        bool stoppedCleanly = false;
        try {
          await _stopEmbeddedNodeStrictly();
          if (NodeUtils.isEmbeddedNodeStopPending) {
            throw LocalizedSyriusException(
              SyriusErrorCode.embeddedNodeStillStopping,
            );
          }
          stoppedCleanly = true;
        } on Object catch (error, stackTrace) {
          addError(error, stackTrace);
          nextDisconnected = true;
          bumpConfirmedNonce = true;
          restartError = error;
        }

        if (stoppedCleanly) {
          final bool readyToLaunch = status != null
              ? status.isReadyToLaunch
              : activeChainId == kChainIdDefaultValue;
          if (readyToLaunch) {
            bool connectedToEmbedded = false;
            try {
              await _flushPendingHtlcResetIfNeeded(
                chainId: activeChainId,
                onHtlcSyncStopped: () {
                  restartHtlcSync = true;
                },
              );
              final bool connected = await _repository.connectToNode(
                kEmbeddedNode,
                requireBundledLaunch: true,
              );
              if (!connected) {
                nextDisconnected = true;
                restartError = SyriusException(
                  event.connectionUnavailableMessage,
                );
              } else {
                connectedToEmbedded = true;
                final int liveChainId = await _verifyEmbeddedLiveChainId(
                  expectedChainId: activeChainId,
                );
                if (_resetHtlcBlockHeightOnChange) {
                  await _repository.resetLastCheckedHtlcBlockHeight(
                    chainId: activeChainId,
                  );
                }
                await _repository.saveSelectedNode(
                  kEmbeddedNode,
                  verifiedChainId: liveChainId,
                );
                nextConnectedNodeChainId = liveChainId;
                nextDisconnected = false;
                NodeUtils.setConnectedNodeChainId(liveChainId);
              }
              bumpConfirmedNonce = true;
            } on Object catch (error, stackTrace) {
              addError(error, stackTrace);
              if (connectedToEmbedded) {
                _repository.disconnectFromNode();
                await _safeStopEmbeddedNode();
              }
              nextDisconnected = true;
              bumpConfirmedNonce = true;
              restartError = error;
            } finally {
              restoreHtlcSyncIfNeeded();
            }
          } else {
            nextDisconnected = true;
            bumpConfirmedNonce = true;
          }
        }
      } else {
        nextConnectedNodeChainId = _reconcileDeferredConnectedChainId(
          liveSnapshotAtStart: liveSnapshotAtStart,
          fallback: state.connectedNodeChainId,
        );
      }

      emit(
        _applyEmbeddedStatus(
          state.copyWith(
            isSavingEmbeddedChainConfig: false,
            connectedNodeChainId: nextConnectedNodeChainId,
            isDisconnected: nextDisconnected,
            embeddedChainConfigSavedNonce:
                state.embeddedChainConfigSavedNonce + 1,
            nodeConfirmedNonce: bumpConfirmedNonce
                ? state.nodeConfirmedNonce + 1
                : state.nodeConfirmedNonce,
          ),
          chainId: activeChainId,
          status: status,
        ),
      );
      NodeUtils.notifyNodeStateChanged();
      _releaseNodeConnectionOperation(operationId);

      if (restartError == null) {
        try {
          await _repository.addNotification(
            WalletNotification(
              title: event.successTitle,
              timestamp: DateTime.now().millisecondsSinceEpoch,
              details: event.successDetails,
              type: NotificationType.changedNode,
            ),
          );
        } on Object catch (notifyError, notifyStackTrace) {
          addError(notifyError, notifyStackTrace);
          await _safeReportError(notifyError, event.errorTitle);
        }
      } else {
        await _safeReportError(restartError, event.errorTitle);
      }
    } on Object catch (error, stackTrace) {
      addError(error, stackTrace);
      final EmbeddedNodeChainStatus? status = _safeGetEmbeddedChainStatus(
        state.clientChainId,
      );
      final int reconciledChainId = willRestartActiveEmbedded
          ? state.connectedNodeChainId
          : _reconcileDeferredConnectedChainId(
              liveSnapshotAtStart: liveSnapshotAtStart,
              fallback: state.connectedNodeChainId,
            );
      emit(
        _applyEmbeddedStatus(
          state.copyWith(
            isSavingEmbeddedChainConfig: false,
            connectedNodeChainId: reconciledChainId,
          ),
          chainId: state.clientChainId,
          status: status,
        ),
      );
      _releaseNodeConnectionOperation(operationId);
      await _safeReportError(error, event.errorTitle);
    } finally {
      restoreHtlcSyncIfNeeded();
      if (_activeNodeConnectionOperationId == operationId &&
          state.isSavingEmbeddedChainConfig) {
        emit(state.copyWith(isSavingEmbeddedChainConfig: false));
      }
      _releaseNodeConnectionOperation(operationId);
    }
  }

  FutureOr<void> _onApproveExternalConfigRequested(
    NodeManagementApproveExternalConfigRequested event,
    Emitter<NodeManagementState> emit,
  ) async {
    bool approved = false;
    final Future<void> approvalFuture = () async {
      try {
        final EmbeddedNodeChainStatus? currentStatus =
            _safeGetEmbeddedChainStatus(state.clientChainId);
        if (currentStatus != null &&
            currentStatus.externalConfig.fingerprint !=
                event.expectedFingerprint) {
          approved = false;
          return;
        }
        approved = await _repository.approveEmbeddedExternalConfig(
          expectedFingerprint: event.expectedFingerprint,
        );
      } on Object catch (error, stackTrace) {
        approved = false;
        addError(error, stackTrace);
        if (event.errorTitle != null) {
          await _safeReportError(error, event.errorTitle!);
        }
      }
    }();
    _pendingExternalConfigApproval = approvalFuture;
    try {
      await approvalFuture;
      final EmbeddedNodeChainStatus? status = _safeGetEmbeddedChainStatus(
        state.clientChainId,
      );
      emit(
        _applyEmbeddedStatus(
          state,
          chainId: state.clientChainId,
          status: status,
        ),
      );
    } finally {
      if (identical(_pendingExternalConfigApproval, approvalFuture)) {
        _pendingExternalConfigApproval = null;
      }
      if (event.completer != null && !event.completer!.isCompleted) {
        event.completer!.complete(approved);
      }
    }
  }

  void _onEmbeddedStatusRefreshed(
    NodeManagementEmbeddedStatusRefreshed event,
    Emitter<NodeManagementState> emit,
  ) {
    final EmbeddedNodeChainStatus? status = _safeGetEmbeddedChainStatus(
      state.clientChainId,
    );
    emit(
      _applyEmbeddedStatus(state, chainId: state.clientChainId, status: status),
    );
  }

  FutureOr<void> _onAutoReceiveToggled(
    NodeManagementAutoReceiveToggled event,
    Emitter<NodeManagementState> emit,
  ) async {
    final bool previous = state.autoReceive;
    emit(state.copyWith(autoReceive: event.enabled));
    try {
      await _repository.saveAutoReceive(enabled: event.enabled);
    } on Object catch (error, stackTrace) {
      addError(error, stackTrace);
      emit(state.copyWith(autoReceive: previous));
      await _repository.reportError(error, event.errorTitle);
      return;
    }
    try {
      if (event.enabled) {
        unawaited(_repository.triggerAutoReceive());
      } else {
        _repository.clearAutoReceivePool();
      }
      await _repository.addNotification(
        WalletNotification(
          title: event.notificationTitle,
          details: event.notificationDetails,
          timestamp: DateTime.now().millisecondsSinceEpoch,
          type: NotificationType.paymentSent,
        ),
      );
    } on Object catch (error, stackTrace) {
      addError(error, stackTrace);
      await _repository.reportError(error, event.errorTitle);
    }
  }
}
