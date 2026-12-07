part of 'node_management_bloc.dart';

/// Base class for [NodeManagementBloc] events.
sealed class NodeManagementEvent extends Equatable {
  /// Creates a [NodeManagementEvent].
  const NodeManagementEvent();

  @override
  List<Object?> get props => <Object?>[];
}

/// Loads initial node chain identifier from the currently connected node.
final class NodeManagementChainIdLoaded extends NodeManagementEvent {
  /// Creates a [NodeManagementChainIdLoaded] event.
  const NodeManagementChainIdLoaded();
}

/// Synchronizes [NodeManagementState.connectedNodeChainId] with a chain
/// identifier already published by [NodeUtils] without making an RPC call.
final class NodeManagementConnectedChainIdSynced extends NodeManagementEvent {
  /// Creates a [NodeManagementConnectedChainIdSynced] event.
  const NodeManagementConnectedChainIdSynced({required this.chainId});

  /// Connected node chain identifier already published for the active node.
  final int chainId;

  @override
  List<Object?> get props => <Object?>[chainId];
}

/// Updates the currently highlighted radio node selection.
final class NodeManagementNodeSelected extends NodeManagementEvent {
  /// Creates a [NodeManagementNodeSelected] event.
  const NodeManagementNodeSelected({required this.node});

  /// Selected node identifier or WebSocket URL.
  final String node;

  @override
  List<Object?> get props => <Object?>[node];
}

/// Confirms connecting to the currently selected node.
final class NodeManagementConfirmNodeRequested extends NodeManagementEvent {
  /// Creates a [NodeManagementConfirmNodeRequested] event.
  const NodeManagementConfirmNodeRequested({
    required this.successTitle,
    required this.successDetails,
    required this.connectionUnavailableMessage,
    required this.connectionFailedTitle,
  });

  /// Localized notification title on success.
  final String successTitle;

  /// Localized notification details on success.
  final String successDetails;

  /// Localized error message if connection returns false.
  final String connectionUnavailableMessage;

  /// Localized error notification title on failure.
  final String connectionFailedTitle;

  @override
  List<Object?> get props => <Object?>[
    successTitle,
    successDetails,
    connectionUnavailableMessage,
    connectionFailedTitle,
  ];
}

/// Resolves a pending chain identifier mismatch confirmation prompt.
final class NodeManagementChainIdMismatchResolved extends NodeManagementEvent {
  /// Creates a [NodeManagementChainIdMismatchResolved] event.
  const NodeManagementChainIdMismatchResolved({
    required this.proceed,
    required this.connectionFailedTitle,
    this.connectionUnavailableMessage,
  });

  /// Whether the user chose to proceed despite the chain ID mismatch.
  final bool proceed;

  /// Localized error notification title if fallback reconnect fails.
  final String connectionFailedTitle;

  /// Localized error message if reconnecting returns false.
  final String? connectionUnavailableMessage;

  @override
  List<Object?> get props => <Object?>[
    proceed,
    connectionFailedTitle,
    connectionUnavailableMessage,
  ];
}

/// Adds a new custom node URL.
final class NodeManagementAddNodeRequested extends NodeManagementEvent {
  /// Creates a [NodeManagementAddNodeRequested] event.
  const NodeManagementAddNodeRequested({
    required this.node,
    required this.duplicateDetails,
    required this.duplicateTitle,
    required this.successTitle,
    required this.successDetails,
    required this.errorTitle,
  });

  /// Node URL to add.
  final String node;

  /// Localized duplicate node error details.
  final String duplicateDetails;

  /// Localized duplicate node error title.
  final String duplicateTitle;

  /// Localized notification title on success.
  final String successTitle;

  /// Localized notification details on success.
  final String successDetails;

  /// Localized error title on unexpected failure.
  final String errorTitle;

  @override
  List<Object?> get props => <Object?>[
    node,
    duplicateDetails,
    duplicateTitle,
    successTitle,
    successDetails,
    errorTitle,
  ];
}

/// Updates an existing custom node URL.
final class NodeManagementEditNodeRequested extends NodeManagementEvent {
  /// Creates a [NodeManagementEditNodeRequested] event.
  const NodeManagementEditNodeRequested({
    required this.oldNode,
    required this.newNode,
    required this.emptyErrorMessage,
    required this.tooLongErrorMessage,
    required this.duplicateErrorMessage,
    required this.errorTitle,
  });

  /// Existing node URL.
  final String oldNode;

  /// Replacement node URL.
  final String newNode;

  /// Localized error when [newNode] is empty.
  final String emptyErrorMessage;

  /// Localized error when [newNode] exceeds max length.
  final String tooLongErrorMessage;

  /// Localized error when [newNode] already exists.
  final String duplicateErrorMessage;

  /// Localized notification error title on unexpected failure.
  final String errorTitle;

  @override
  List<Object?> get props => <Object?>[
    oldNode,
    newNode,
    emptyErrorMessage,
    tooLongErrorMessage,
    duplicateErrorMessage,
    errorTitle,
  ];
}

/// Deletes a custom node URL from Hive storage.
final class NodeManagementDeleteNodeRequested extends NodeManagementEvent {
  /// Creates a [NodeManagementDeleteNodeRequested] event.
  const NodeManagementDeleteNodeRequested({
    required this.node,
    required this.errorTitle,
  });

  /// Node URL to remove.
  final String node;

  /// Localized error notification title on failure.
  final String errorTitle;

  @override
  List<Object?> get props => <Object?>[node, errorTitle];
}

/// Persists a new client chain identifier.
final class NodeManagementChainIdChanged extends NodeManagementEvent {
  /// Creates a [NodeManagementChainIdChanged] event.
  const NodeManagementChainIdChanged({
    required this.newChainId,
    required this.successTitle,
    required this.successDetails,
    required this.errorTitle,
    this.connectionUnavailableMessage,
  });

  /// Target client chain identifier.
  final int newChainId;

  /// Localized notification title on success.
  final String successTitle;

  /// Localized notification details on success.
  final String successDetails;

  /// Localized error title on failure.
  final String errorTitle;

  /// Optional localized error message if restarting the embedded node onto
  /// [newChainId] fails to establish a WebSocket connection.
  final String? connectionUnavailableMessage;

  @override
  List<Object?> get props => <Object?>[
    newChainId,
    successTitle,
    successDetails,
    errorTitle,
    connectionUnavailableMessage,
  ];
}

/// Wipes allowlisted sync databases for the confirmed [chainId] and optionally
/// restarts the embedded node to resync cleanly from genesis.
final class NodeManagementWipeEmbeddedNodeRequested
    extends NodeManagementEvent {
  /// Creates a [NodeManagementWipeEmbeddedNodeRequested] event.
  const NodeManagementWipeEmbeddedNodeRequested({
    required this.chainId,
    required this.successTitle,
    required this.successDetails,
    required this.connectionUnavailableMessage,
    required this.errorTitle,
    this.wipedOnlySuccessTitle,
    this.wipedOnlySuccessDetails,
    this.restartAfterWipe = true,
  });

  /// Chain identifier confirmed by the user for wiping; aborted if the active
  /// client chain changed before execution.
  final int chainId;

  /// Whether the user confirmed restarting the embedded node after wiping.
  ///
  /// The embedded node is restarted only when [restartAfterWipe] is `true`,
  /// [kEmbeddedNode] was the confirmed node, and fresh pre-launch readiness
  /// checks pass; if readiness fails before wiping on a restarting wipe, the
  /// operation aborts without disconnecting or deleting sync data. When
  /// `false`, a confirmed wipe-only request still wipes sync data even when
  /// genesis is missing/invalid and never restarts the embedded node even if a
  /// valid `genesis.json` is placed on disk while the confirmation dialog is
  /// open.
  final bool restartAfterWipe;

  /// Localized notification title when wipe succeeded and embedded resync
  /// restarted.
  final String successTitle;

  /// Localized notification details when wipe succeeded and embedded resync
  /// restarted.
  final String successDetails;

  /// Optional localized notification title when sync data was wiped without
  /// starting/restarting the embedded node (for example, while staying on a
  /// remote node or when custom-chain genesis is missing).
  final String? wipedOnlySuccessTitle;

  /// Optional localized notification details when sync data was wiped without
  /// starting/restarting the embedded node.
  final String? wipedOnlySuccessDetails;

  /// Localized error message if reconnecting to the restarted embedded node
  /// fails.
  final String connectionUnavailableMessage;

  /// Localized error notification title on failure.
  final String errorTitle;

  @override
  List<Object?> get props => <Object?>[
    chainId,
    restartAfterWipe,
    successTitle,
    successDetails,
    wipedOnlySuccessTitle,
    wipedOnlySuccessDetails,
    connectionUnavailableMessage,
    errorTitle,
  ];
}

/// Restarts the embedded node on the active Chain ID without deleting synced
/// chain data.
final class NodeManagementRestartEmbeddedNodeRequested
    extends NodeManagementEvent {
  /// Creates a [NodeManagementRestartEmbeddedNodeRequested] event.
  const NodeManagementRestartEmbeddedNodeRequested({
    required this.successTitle,
    required this.successDetails,
    required this.connectionUnavailableMessage,
    required this.errorTitle,
  });

  /// Localized notification title on success.
  final String successTitle;

  /// Localized notification details on success.
  final String successDetails;

  /// Localized error message if reconnecting to the restarted embedded node
  /// fails.
  final String connectionUnavailableMessage;

  /// Localized error notification title on failure.
  final String errorTitle;

  @override
  List<Object?> get props => <Object?>[
    successTitle,
    successDetails,
    connectionUnavailableMessage,
    errorTitle,
  ];
}

/// Saves per-Chain-ID embedded node configuration (`genesis.json` path and
/// optional P2P seeders), optionally restarting the embedded node if active.
final class NodeManagementEmbeddedChainConfigSaved extends NodeManagementEvent {
  /// Creates a [NodeManagementEmbeddedChainConfigSaved] event.
  const NodeManagementEmbeddedChainConfigSaved({
    required this.chainId,
    required this.config,
    required this.successTitle,
    required this.successDetails,
    required this.connectionUnavailableMessage,
    required this.errorTitle,
    this.restartIfActive = true,
  });

  /// Chain identifier whose embedded node configuration is being saved.
  final int chainId;

  /// Updated per-chain embedded node configuration.
  final EmbeddedNodeChainConfig config;

  /// Whether to restart the embedded node immediately when it is the active
  /// node and [chainId] matches the current client chain ID.
  final bool restartIfActive;

  /// Localized notification title on success.
  final String successTitle;

  /// Localized notification details on success.
  final String successDetails;

  /// Localized error message if restarting the embedded node fails to connect.
  final String connectionUnavailableMessage;

  /// Localized error notification title on failure.
  final String errorTitle;

  @override
  List<Object?> get props => <Object?>[
    chainId,
    config,
    restartIfActive,
    successTitle,
    successDetails,
    connectionUnavailableMessage,
    errorTitle,
  ];
}

/// Refreshes the active chain's embedded node data path and genesis validation
/// status from storage/filesystem.
final class NodeManagementEmbeddedStatusRefreshed extends NodeManagementEvent {
  /// Creates a [NodeManagementEmbeddedStatusRefreshed] event.
  const NodeManagementEmbeddedStatusRefreshed();
}

/// Persists explicit user approval to modify the detected standalone `znnd`
/// `config.json` fingerprint and refreshes embedded node status.
final class NodeManagementApproveExternalConfigRequested
    extends NodeManagementEvent {
  /// Creates a [NodeManagementApproveExternalConfigRequested] event.
  const NodeManagementApproveExternalConfigRequested({
    required this.expectedFingerprint,
    this.errorTitle,
    this.completer,
  });

  /// Exact standalone `config.json` fingerprint displayed to the user when
  /// confirmation was requested.
  final String expectedFingerprint;

  /// Optional localized error notification title if persisting approval fails.
  final String? errorTitle;

  /// Optional completer resolved with `true` when approval persisted for
  /// [expectedFingerprint], or `false` when the on-disk config changed or
  /// approval failed.
  final Completer<bool>? completer;

  @override
  List<Object?> get props => <Object?>[
    expectedFingerprint,
    errorTitle,
    completer,
  ];
}

/// Toggles auto-receive preference on the standalone Node Management screen.
final class NodeManagementAutoReceiveToggled extends NodeManagementEvent {
  /// Creates a [NodeManagementAutoReceiveToggled] event.
  const NodeManagementAutoReceiveToggled({
    required this.enabled,
    required this.notificationTitle,
    required this.notificationDetails,
    required this.errorTitle,
  });

  /// Desired auto-receive setting.
  final bool enabled;

  /// Localized notification title on success.
  final String notificationTitle;

  /// Localized notification details on success.
  final String notificationDetails;

  /// Localized error title on failure.
  final String errorTitle;

  @override
  List<Object?> get props => <Object?>[
    enabled,
    notificationTitle,
    notificationDetails,
    errorTitle,
  ];
}
