part of 'node_management_bloc.dart';

/// Pending chain identifier mismatch details awaiting user confirmation.
class NodeChainIdMismatchPrompt extends Equatable {
  /// Creates a [NodeChainIdMismatchPrompt].
  const NodeChainIdMismatchPrompt({
    required this.node,
    required this.previousNode,
    required this.nodeChainId,
    required this.clientChainId,
    required this.successTitle,
    required this.successDetails,
    this.reconnectFailed = false,
    this.connectedToTarget = true,
  });

  /// Target node that reported a mismatched chain identifier.
  final String node;

  /// Previously confirmed node to reconnect to if the user cancels.
  final String previousNode;

  /// Chain identifier reported by [node].
  final int nodeChainId;

  /// Currently configured client chain identifier.
  final int clientChainId;

  /// Localized notification title if the user confirms switching.
  final String successTitle;

  /// Localized notification details if the user confirms switching.
  final String successDetails;

  /// Whether reconnecting to [previousNode] failed, requiring an explicit
  /// retry or proceed decision.
  final bool reconnectFailed;

  /// Whether the live WebSocket client was already switched to [node] before
  /// detecting the mismatch (for example, when starting the embedded node or
  /// when independent probing was not used).
  final bool connectedToTarget;

  /// Returns a copy of this prompt with updated fields.
  NodeChainIdMismatchPrompt copyWith({
    bool? reconnectFailed,
    bool? connectedToTarget,
  }) {
    return NodeChainIdMismatchPrompt(
      node: node,
      previousNode: previousNode,
      nodeChainId: nodeChainId,
      clientChainId: clientChainId,
      successTitle: successTitle,
      successDetails: successDetails,
      reconnectFailed: reconnectFailed ?? this.reconnectFailed,
      connectedToTarget: connectedToTarget ?? this.connectedToTarget,
    );
  }

  @override
  List<Object?> get props => <Object?>[
    node,
    previousNode,
    nodeChainId,
    clientChainId,
    successTitle,
    successDetails,
    reconnectFailed,
    connectedToTarget,
  ];
}

/// State emitted by [NodeManagementBloc].
class NodeManagementState extends Equatable {
  /// Creates a [NodeManagementState].
  const NodeManagementState({
    required this.nodes,
    required this.selectedNode,
    required this.confirmedNode,
    required this.clientChainId,
    required this.connectedNodeChainId,
    required this.autoReceive,
    this.isConfirmingNode = false,
    this.isAddingNode = false,
    this.isConfirmingChainId = false,
    this.isWipingEmbeddedNode = false,
    this.isRestartingEmbeddedNode = false,
    this.isSavingEmbeddedChainConfig = false,
    this.isDisconnected = false,
    this.embeddedNodeDataPath = '',
    this.embeddedChainConfig = const EmbeddedNodeChainConfig(),
    this.effectiveEmbeddedGenesisPath,
    this.isEmbeddedGenesisAutoDetected = false,
    this.embeddedNodeConfigError,
    this.embeddedExternalConfig = const EmbeddedNodeExternalConfigInfo(),
    this.editingNode,
    this.editNodeError,
    this.editNodeErrorTarget,
    this.pendingChainIdMismatch,
    this.nodeConfirmedNonce = 0,
    this.nodeAddedNonce = 0,
    this.chainIdChangedNonce = 0,
    this.nodeEditedNonce = 0,
    this.embeddedChainConfigSavedNonce = 0,
  });

  /// All available node options.
  final List<String> nodes;

  /// Currently selected radio node option.
  final String selectedNode;

  /// Currently active/confirmed connected node.
  final String confirmedNode;

  /// Configured client chain identifier.
  final int clientChainId;

  /// Chain identifier reported by the currently connected node.
  final int connectedNodeChainId;

  /// Auto-receive preference value (used by NodeManagementScreen).
  final bool autoReceive;

  /// Whether node connection confirmation is in progress.
  final bool isConfirmingNode;

  /// Whether adding a custom node is in progress.
  final bool isAddingNode;

  /// Whether saving a new client chain ID is in progress.
  final bool isConfirmingChainId;

  /// Whether wiping embedded node chain data and resyncing is in progress.
  final bool isWipingEmbeddedNode;

  /// Whether restarting the embedded node is in progress.
  final bool isRestartingEmbeddedNode;

  /// Whether saving per-chain embedded node configuration is in progress.
  final bool isSavingEmbeddedChainConfig;

  /// Whether any serialized node/embedded-node lifecycle operation is active.
  bool get isNodeOperationInProgress =>
      isConfirmingNode ||
      isConfirmingChainId ||
      isWipingEmbeddedNode ||
      isRestartingEmbeddedNode ||
      isSavingEmbeddedChainConfig;

  /// Whether the active node connection was lost after a failed rollback,
  /// reconnect attempt, or unconfigured custom chain embedded node stop.
  final bool isDisconnected;

  /// Resolved embedded node data directory for [clientChainId].
  final String embeddedNodeDataPath;

  /// Saved per-chain embedded node configuration for [clientChainId].
  final EmbeddedNodeChainConfig embeddedChainConfig;

  /// Resolved `genesis.json` path (configured override or auto-detected
  /// `<chainDataDir>/genesis.json`) for [clientChainId], if available.
  final String? effectiveEmbeddedGenesisPath;

  /// Whether [effectiveEmbeddedGenesisPath] was auto-detected from
  /// `<chainDataDir>/genesis.json`.
  final bool isEmbeddedGenesisAutoDetected;

  /// Pre-launch configuration error for running the embedded node on
  /// [clientChainId], or `null` when ready to launch.
  final LocalizedSyriusException? embeddedNodeConfigError;

  /// Standalone `znnd` configuration detection & approval snapshot for
  /// `<defaultDataDir>/config.json`.
  final EmbeddedNodeExternalConfigInfo embeddedExternalConfig;

  /// Custom node currently being edited, if any.
  final String? editingNode;

  /// Validation error message from the last node edit attempt, if any.
  final String? editNodeError;

  /// Node associated with [editNodeError], if any.
  final String? editNodeErrorTarget;

  /// Pending chain ID mismatch prompt requiring user confirmation, if any.
  final NodeChainIdMismatchPrompt? pendingChainIdMismatch;

  /// Incremented whenever a node switch, restart, or wipe-and-resync completes.
  final int nodeConfirmedNonce;

  /// Incremented whenever a custom node is added successfully.
  final int nodeAddedNonce;

  /// Incremented whenever the client chain ID is updated successfully.
  final int chainIdChangedNonce;

  /// Incremented whenever a custom node edit succeeds.
  final int nodeEditedNonce;

  /// Incremented whenever per-chain embedded node configuration is saved.
  final int embeddedChainConfigSavedNonce;

  /// Returns a copy of this state with updated fields.
  NodeManagementState copyWith({
    List<String>? nodes,
    String? selectedNode,
    String? confirmedNode,
    int? clientChainId,
    int? connectedNodeChainId,
    bool? autoReceive,
    bool? isConfirmingNode,
    bool? isAddingNode,
    bool? isConfirmingChainId,
    bool? isWipingEmbeddedNode,
    bool? isRestartingEmbeddedNode,
    bool? isSavingEmbeddedChainConfig,
    bool? isDisconnected,
    String? embeddedNodeDataPath,
    EmbeddedNodeChainConfig? embeddedChainConfig,
    String? effectiveEmbeddedGenesisPath,
    bool clearEffectiveEmbeddedGenesisPath = false,
    bool? isEmbeddedGenesisAutoDetected,
    LocalizedSyriusException? embeddedNodeConfigError,
    bool clearEmbeddedNodeConfigError = false,
    EmbeddedNodeExternalConfigInfo? embeddedExternalConfig,
    String? editingNode,
    bool clearEditingNode = false,
    String? editNodeError,
    String? editNodeErrorTarget,
    bool clearEditNodeError = false,
    NodeChainIdMismatchPrompt? pendingChainIdMismatch,
    bool clearPendingChainIdMismatch = false,
    int? nodeConfirmedNonce,
    int? nodeAddedNonce,
    int? chainIdChangedNonce,
    int? nodeEditedNonce,
    int? embeddedChainConfigSavedNonce,
  }) {
    return NodeManagementState(
      nodes: nodes ?? this.nodes,
      selectedNode: selectedNode ?? this.selectedNode,
      confirmedNode: confirmedNode ?? this.confirmedNode,
      clientChainId: clientChainId ?? this.clientChainId,
      connectedNodeChainId: connectedNodeChainId ?? this.connectedNodeChainId,
      autoReceive: autoReceive ?? this.autoReceive,
      isConfirmingNode: isConfirmingNode ?? this.isConfirmingNode,
      isAddingNode: isAddingNode ?? this.isAddingNode,
      isConfirmingChainId: isConfirmingChainId ?? this.isConfirmingChainId,
      isWipingEmbeddedNode: isWipingEmbeddedNode ?? this.isWipingEmbeddedNode,
      isRestartingEmbeddedNode:
          isRestartingEmbeddedNode ?? this.isRestartingEmbeddedNode,
      isSavingEmbeddedChainConfig:
          isSavingEmbeddedChainConfig ?? this.isSavingEmbeddedChainConfig,
      isDisconnected: isDisconnected ?? this.isDisconnected,
      embeddedNodeDataPath: embeddedNodeDataPath ?? this.embeddedNodeDataPath,
      embeddedChainConfig: embeddedChainConfig ?? this.embeddedChainConfig,
      effectiveEmbeddedGenesisPath: clearEffectiveEmbeddedGenesisPath
          ? null
          : (effectiveEmbeddedGenesisPath ?? this.effectiveEmbeddedGenesisPath),
      isEmbeddedGenesisAutoDetected:
          isEmbeddedGenesisAutoDetected ?? this.isEmbeddedGenesisAutoDetected,
      embeddedNodeConfigError: clearEmbeddedNodeConfigError
          ? null
          : (embeddedNodeConfigError ?? this.embeddedNodeConfigError),
      embeddedExternalConfig:
          embeddedExternalConfig ?? this.embeddedExternalConfig,
      editingNode: clearEditingNode ? null : (editingNode ?? this.editingNode),
      editNodeError: clearEditNodeError
          ? null
          : (editNodeError ?? this.editNodeError),
      editNodeErrorTarget: clearEditNodeError
          ? null
          : (editNodeErrorTarget ?? this.editNodeErrorTarget),
      pendingChainIdMismatch: clearPendingChainIdMismatch
          ? null
          : (pendingChainIdMismatch ?? this.pendingChainIdMismatch),
      nodeConfirmedNonce: nodeConfirmedNonce ?? this.nodeConfirmedNonce,
      nodeAddedNonce: nodeAddedNonce ?? this.nodeAddedNonce,
      chainIdChangedNonce: chainIdChangedNonce ?? this.chainIdChangedNonce,
      nodeEditedNonce: nodeEditedNonce ?? this.nodeEditedNonce,
      embeddedChainConfigSavedNonce:
          embeddedChainConfigSavedNonce ?? this.embeddedChainConfigSavedNonce,
    );
  }

  @override
  List<Object?> get props => <Object?>[
    nodes,
    selectedNode,
    confirmedNode,
    clientChainId,
    connectedNodeChainId,
    autoReceive,
    isConfirmingNode,
    isAddingNode,
    isConfirmingChainId,
    isWipingEmbeddedNode,
    isRestartingEmbeddedNode,
    isSavingEmbeddedChainConfig,
    isDisconnected,
    embeddedNodeDataPath,
    embeddedChainConfig,
    effectiveEmbeddedGenesisPath,
    isEmbeddedGenesisAutoDetected,
    embeddedNodeConfigError,
    embeddedExternalConfig,
    editingNode,
    editNodeError,
    editNodeErrorTarget,
    pendingChainIdMismatch,
    nodeConfirmedNonce,
    nodeAddedNonce,
    chainIdChangedNonce,
    nodeEditedNonce,
    embeddedChainConfigSavedNonce,
  ];
}
