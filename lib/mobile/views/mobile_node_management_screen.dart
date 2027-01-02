import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/mobile/views/mobile_notification_overlay.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Reachability, latency, and Chain ID probe outcome for a candidate mobile
/// node URL.
class MobileNodeProbeResult {
  /// Creates a [MobileNodeProbeResult].
  const MobileNodeProbeResult({
    required this.reachable,
    this.latencyMs,
    this.chainId,
  });

  /// Whether the WebSocket endpoint accepted a connection.
  final bool reachable;

  /// Measured round-trip latency in milliseconds when reachable.
  final int? latencyMs;

  /// Reported `chainIdentifier` from `ledger.getFrontierMomentum`, if any.
  final int? chainId;
}

/// Validates a custom node URL on mobile, requiring a secure `wss://` scheme
/// (case-insensitive per RFC 3986) with an explicit port and rejecting
/// insecure `ws://` URLs (including loopback hosts).
String? validateMobileNodeUrl(String? raw, {required AppLocalizations l10n}) {
  final String trimmed = raw?.trim() ?? '';
  if (trimmed.isEmpty) {
    return null;
  }
  final String lower = trimmed.toLowerCase();
  if (lower.startsWith('ws://')) {
    return l10n.nodeUrlMustUseWss;
  }
  if (!InputValidators.isValidNodeUrl(trimmed, allowLoopbackWs: false)) {
    return lower.startsWith('wss://')
        ? l10n.invalidNode
        : l10n.nodeUrlMustUseWss;
  }
  return null;
}

String _displaySafeNodeUrl(String raw) {
  final String trimmed = raw.trim();
  if (trimmed.isEmpty || !trimmed.contains('://')) {
    return trimmed;
  }
  return InputValidators.redactNodeUrlForDisplay(trimmed);
}

/// Touch-first mobile Node Management screen adapting the Syrius Settings Node
/// pane for remote `wss://` community and custom nodes.
class MobileNodeManagementScreen extends StatelessWidget {
  /// Creates a [MobileNodeManagementScreen].
  const MobileNodeManagementScreen({
    this.bloc,
    this.onNodeChanged,
    this.peersBloc,
    @visibleForTesting this.probeNode,
    super.key,
  });

  /// Optional injected BLoC for testing.
  final NodeManagementBloc? bloc;

  /// Optional callback invoked when a node switch is confirmed.
  final void Function(String node, int chainId)? onNodeChanged;

  /// Optional [PeersBloc] override for testing.
  final PeersBloc? peersBloc;

  /// Optional node probe override for deterministic widget tests.
  @visibleForTesting
  final Future<MobileNodeProbeResult> Function(String node)? probeNode;

  @override
  Widget build(BuildContext context) {
    final NodeManagementBloc? injected = bloc;
    final Widget view = _MobileNodeManagementView(
      onNodeChanged: onNodeChanged,
      peersBloc: peersBloc,
      probeNode: probeNode,
    );
    if (injected != null) {
      return BlocProvider<NodeManagementBloc>.value(
        value: injected,
        child: view,
      );
    }
    return BlocProvider<NodeManagementBloc>(
      create: (_) => NodeManagementBloc(
        checkChainIdMismatch: true,
        resetHtlcBlockHeightOnChange: false,
      )..add(const NodeManagementChainIdLoaded()),
      child: view,
    );
  }
}

class _MobileNodeManagementView extends StatefulWidget {
  const _MobileNodeManagementView({
    this.onNodeChanged,
    this.peersBloc,
    this.probeNode,
  });

  final void Function(String node, int chainId)? onNodeChanged;
  final PeersBloc? peersBloc;
  final Future<MobileNodeProbeResult> Function(String node)? probeNode;

  @override
  State<_MobileNodeManagementView> createState() =>
      _MobileNodeManagementViewState();
}

class _MobileNodeManagementViewState extends State<_MobileNodeManagementView> {
  static const List<int> _kPresetChainIds = <int>[1, 3];

  /// Segment value for a custom chain ID. Valid chain IDs are positive.
  static const int _kCustomChainOption = 0;

  final TextEditingController _newNodeController = TextEditingController();
  final TextEditingController _customChainIdController =
      TextEditingController();
  final Map<String, MobileNodeProbeResult> _probes =
      <String, MobileNodeProbeResult>{};
  int _probeGeneration = 0;
  List<String> _lastProbedNodes = const <String>[];
  bool _probeSchedulePending = false;
  bool _peersExpanded = false;
  bool _customChainIdOpen = false;
  PeersBloc? _ownedPeersBloc;

  @override
  void initState() {
    super.initState();
    NodeUtils.connectionStateListenable.addListener(_onNodeConnectionChanged);
  }

  static bool _nodeListsMatch(List<String> a, List<String> b) =>
      a.length == b.length && a.every(b.contains);

  @override
  void dispose() {
    NodeUtils.connectionStateListenable.removeListener(
      _onNodeConnectionChanged,
    );
    _probeGeneration++;
    unawaited(_ownedPeersBloc?.close());
    _ownedPeersBloc = null;
    _newNodeController.dispose();
    _customChainIdController.dispose();
    super.dispose();
  }

  void _triggerProbes(List<String> nodes) {
    final List<String> previousNodes = _lastProbedNodes;
    final bool hadRemovedNodes = previousNodes.any(
      (String node) => !nodes.contains(node),
    );
    _lastProbedNodes = List<String>.from(nodes);
    _probes.removeWhere((String key, _) => !nodes.contains(key));
    if (hadRemovedNodes) {
      ++_probeGeneration;
    }
    if (widget.probeNode == null &&
        WidgetsBinding.instance is! WidgetsFlutterBinding) {
      return;
    }
    final List<String> nodesToProbe = previousNodes.isEmpty
        ? nodes
        : nodes
              .where((String node) => !_probes.containsKey(node))
              .toList(growable: false);
    if (nodesToProbe.isEmpty) {
      return;
    }
    final int gen = ++_probeGeneration;
    for (final String node in nodesToProbe) {
      unawaited(_probeSingleNode(node, gen));
    }
  }

  bool _shouldAcceptProbeResult(String node, int generation) =>
      mounted &&
      generation == _probeGeneration &&
      _lastProbedNodes.contains(node);

  Future<void> _probeSingleNode(String node, int generation) async {
    if (widget.probeNode != null) {
      try {
        final MobileNodeProbeResult result = await widget.probeNode!(node);
        if (_shouldAcceptProbeResult(node, generation)) {
          setState(() => _probes[node] = result);
        }
      } on Object {
        if (_shouldAcceptProbeResult(node, generation)) {
          setState(
            () => _probes[node] = const MobileNodeProbeResult(reachable: false),
          );
        }
      }
      return;
    }

    final Uri? uri = Uri.tryParse(node);
    if (uri == null || uri.scheme.toLowerCase() != 'wss') {
      if (_shouldAcceptProbeResult(node, generation)) {
        setState(
          () => _probes[node] = const MobileNodeProbeResult(reachable: false),
        );
      }
      return;
    }

    WebSocket? socket;
    try {
      final Stopwatch sw = Stopwatch()..start();
      final Future<WebSocket> connectFuture = WebSocket.connect(node);
      try {
        socket = await connectFuture.timeout(
          const Duration(milliseconds: 2200),
        );
      } on TimeoutException {
        unawaited(
          connectFuture
              .then((WebSocket lateSocket) => lateSocket.close())
              .catchError((Object _) {}),
        );
        rethrow;
      }
      final Completer<int?> chainCompleter = Completer<int?>();
      final StreamSubscription<dynamic> sub = socket.listen(
        (dynamic data) {
          if (chainCompleter.isCompleted) {
            return;
          }
          try {
            final Object? decoded = json.decode(data.toString());
            if (decoded is Map<String, dynamic>) {
              final Object? result = decoded['result'];
              if (result is Map<String, dynamic>) {
                final Object? cid = result['chainIdentifier'];
                if (cid is int) {
                  chainCompleter.complete(cid);
                  return;
                }
              }
            }
            chainCompleter.complete(null);
          } on Object {
            if (!chainCompleter.isCompleted) {
              chainCompleter.complete(null);
            }
          }
        },
        onError: (_) {
          if (!chainCompleter.isCompleted) {
            chainCompleter.complete(null);
          }
        },
        onDone: () {
          if (!chainCompleter.isCompleted) {
            chainCompleter.complete(null);
          }
        },
      );
      socket.add(
        json.encode(<String, Object>{
          'jsonrpc': '2.0',
          'id': 1,
          'method': 'ledger.getFrontierMomentum',
          'params': const <Object>[],
        }),
      );
      final int? chainId = await chainCompleter.future.timeout(
        const Duration(milliseconds: 1800),
        onTimeout: () => null,
      );
      sw.stop();
      await sub.cancel();
      if (_shouldAcceptProbeResult(node, generation)) {
        setState(() {
          _probes[node] = MobileNodeProbeResult(
            reachable: true,
            latencyMs: sw.elapsedMilliseconds.clamp(1, 9999),
            chainId: chainId,
          );
        });
      }
    } on Object {
      if (_shouldAcceptProbeResult(node, generation)) {
        setState(
          () => _probes[node] = const MobileNodeProbeResult(reachable: false),
        );
      }
    } finally {
      try {
        await socket?.close();
      } on Object catch (_) {}
    }
  }

  PeersBloc? _tryReadPeersBloc(BuildContext context) {
    if (widget.peersBloc != null) {
      return widget.peersBloc;
    }
    try {
      return Provider.of<PeersBloc>(context, listen: false);
    } on Object {
      // Fall through to a route-owned PeersBloc when zenon is initialized.
    }
    if (_ownedPeersBloc != null) {
      return _ownedPeersBloc;
    }
    final Zenon? sdk = zenon;
    if (sdk == null) {
      return null;
    }
    Stream<bool>? restartedStream;
    try {
      restartedStream = sdk.wsClient.restartedStream;
    } on Object {
      restartedStream = null;
    }
    return _ownedPeersBloc = PeersBloc(
      zenon: sdk,
      wsRestartedStream: restartedStream,
    );
  }

  Future<void> _showEditCustomNodeDialog(
    BuildContext context,
    NodeManagementBloc bloc,
    String oldNode,
  ) async {
    final String? updated = await showSyriusBlurredDialog<String>(
      context: context,
      maxWidth: 440,
      builder: (_) => _MobileEditCustomNodeDialog(initialNode: oldNode),
    );
    if (updated != null &&
        updated.isNotEmpty &&
        updated != oldNode &&
        context.mounted) {
      bloc.add(
        NodeManagementEditNodeRequested(
          oldNode: oldNode,
          newNode: updated,
          emptyErrorMessage: context.l10n.invalidNode,
          tooLongErrorMessage: context.l10n.invalidNode,
          duplicateErrorMessage: context.l10n.nodeAlreadyExistsNamed(updated),
          errorTitle: context.l10n.somethingWentWrong,
        ),
      );
    }
  }

  void _onNodeConnectionChanged() {
    if (!mounted) {
      return;
    }
    final int? liveNodeChainId =
        NodeUtils.connectionStateListenable.value.connectedNodeChainId;
    if (liveNodeChainId == null) {
      return;
    }
    try {
      final NodeManagementBloc bloc = context.read<NodeManagementBloc>();
      if (bloc.state.connectedNodeChainId != liveNodeChainId ||
          bloc.state.isNodeOperationInProgress) {
        bloc.add(
          NodeManagementConnectedChainIdSynced(chainId: liveNodeChainId),
        );
      }
    } on Object {
      // Ignore if BLoC is unavailable or closed during teardown.
    }
  }

  void _applyChainId(
    BuildContext context,
    NodeManagementBloc bloc,
    NodeManagementState state,
    int nextId,
  ) {
    if (nextId <= 0 ||
        nextId == state.clientChainId ||
        state.isNodeOperationInProgress) {
      return;
    }
    final String safeNode = _displaySafeNodeUrl(state.confirmedNode);
    bloc.add(
      NodeManagementChainIdChanged(
        newChainId: nextId,
        successTitle: context.l10n.changedClientChainIdentifier(nextId),
        successDetails: context.l10n.changedClientChainIdentifierFromTo(
          state.clientChainId,
          nextId,
        ),
        errorTitle: context.l10n.errorSettingClientChainIdentifier,
        connectionUnavailableMessage: context.l10n
            .connectionCouldNotBeEstablished(safeNode),
      ),
    );
  }

  Future<void> _showMismatchDialog(
    BuildContext context,
    NodeChainIdMismatchPrompt prompt,
  ) async {
    final bool? proceed = await showDialogWithNoAndYesOptions(
      context: context,
      isBarrierDismissible: false,
      title: context.l10n.chainIdentifierMismatch,
      description: context.l10n.nodeHasDifferentChainIdentifier(
        _displaySafeNodeUrl(prompt.node),
        prompt.nodeChainId,
        prompt.clientChainId,
      ),
    );
    if (!context.mounted) {
      return;
    }
    context.read<NodeManagementBloc>().add(
      NodeManagementChainIdMismatchResolved(
        proceed: proceed ?? false,
        connectionFailedTitle: context.l10n.connectionFailed,
        connectionUnavailableMessage: context.l10n.couldNotReconnectToNode(
          _displaySafeNodeUrl(
            (proceed ?? false) ? prompt.node : prompt.previousNode,
          ),
        ),
      ),
    );
  }

  void _confirmSelectedNode(BuildContext context, String node) {
    final String safeNode = _displaySafeNodeUrl(node);
    context.read<NodeManagementBloc>().add(
      NodeManagementConfirmNodeRequested(
        successTitle: context.l10n.connected,
        successDetails: context.l10n.successfullyConnectedToNode(safeNode),
        connectionUnavailableMessage: context.l10n
            .connectionCouldNotBeEstablished(safeNode),
        connectionFailedTitle: context.l10n.connectionFailed,
      ),
    );
  }

  void _addCustomNode(BuildContext context) {
    final String raw = _newNodeController.text.trim();
    if (raw.isEmpty || validateMobileNodeUrl(raw, l10n: context.l10n) != null) {
      return;
    }
    context.read<NodeManagementBloc>().add(
      NodeManagementAddNodeRequested(
        node: raw,
        duplicateDetails: context.l10n.nodeAlreadyExistsNamed(raw),
        duplicateTitle: context.l10n.nodeAlreadyExists,
        successTitle: context.l10n.addNode,
        successDetails: context.l10n.successfullyAddedNode(raw),
        errorTitle: context.l10n.errorAddingNewNode,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;

    return BlocSelector<NodeManagementBloc, NodeManagementState, bool>(
      selector: (NodeManagementState state) =>
          state.isConfirmingNode || state.isConfirmingChainId,
      builder: (BuildContext context, bool isSwitchingNode) {
        final bool canDismissRoute =
            ModalRoute.of(context)?.impliesAppBarDismissal ?? false;
        return PopScope(
          canPop: !isSwitchingNode,
          child: Scaffold(
            backgroundColor: tokens.shellBackground,
            appBar: AppBar(
              backgroundColor: tokens.shellBackground,
              elevation: 0,
              leading: canDismissRoute
                  ? BackButton(
                      onPressed: isSwitchingNode
                          ? null
                          : () => Navigator.of(context).maybePop(),
                    )
                  : null,
              title: Text(
                context.l10n.nodeManagement,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: tokens.textPrimary,
                ),
              ),
            ),
            body: SafeArea(
              child: MobileNotificationOverlay(
                child: MultiBlocListener(
                  listeners: <SingleChildWidget>[
                    BlocListener<NodeManagementBloc, NodeManagementState>(
                      listenWhen:
                          (
                            NodeManagementState prev,
                            NodeManagementState curr,
                          ) =>
                              prev.nodeConfirmedNonce !=
                                  curr.nodeConfirmedNonce ||
                              prev.chainIdChangedNonce !=
                                  curr.chainIdChangedNonce,
                      listener:
                          (BuildContext context, NodeManagementState state) {
                            widget.onNodeChanged?.call(
                              state.confirmedNode,
                              state.connectedNodeChainId,
                            );
                          },
                    ),
                  BlocListener<NodeManagementBloc, NodeManagementState>(
                    listenWhen:
                        (NodeManagementState prev, NodeManagementState curr) =>
                            prev.nodeAddedNonce != curr.nodeAddedNonce,
                    listener: (_, _) {
                      _newNodeController.clear();
                      setState(() {});
                    },
                  ),
                  BlocListener<NodeManagementBloc, NodeManagementState>(
                    listenWhen:
                        (NodeManagementState prev, NodeManagementState curr) =>
                            prev.pendingChainIdMismatch !=
                                curr.pendingChainIdMismatch &&
                            curr.pendingChainIdMismatch != null &&
                            !curr.pendingChainIdMismatch!.reconnectFailed,
                    listener:
                        (BuildContext context, NodeManagementState state) {
                          unawaited(
                            _showMismatchDialog(
                              context,
                              state.pendingChainIdMismatch!,
                            ),
                          );
                        },
                  ),
                  BlocListener<NodeManagementBloc, NodeManagementState>(
                    listenWhen:
                        (NodeManagementState prev, NodeManagementState curr) =>
                            curr.editNodeError != null &&
                            curr.editNodeError!.isNotEmpty &&
                            (prev.editNodeError != curr.editNodeError ||
                                prev.editNodeErrorTarget !=
                                    curr.editNodeErrorTarget),
                    listener:
                        (BuildContext context, NodeManagementState state) {
                          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                            SnackBar(content: Text(state.editNodeError!)),
                          );
                        },
                  ),
                ],
                child: BlocBuilder<NodeManagementBloc, NodeManagementState>(
                  builder: (BuildContext context, NodeManagementState state) {
                    final NodeManagementBloc bloc = context
                        .read<NodeManagementBloc>();
                    final String rawInput = _newNodeController.text.trim();
                    final String? newNodeError = rawInput.isNotEmpty
                        ? validateMobileNodeUrl(rawInput, l10n: context.l10n)
                        : null;
                    final bool isBusy =
                        state.isConfirmingNode || state.isConfirmingChainId;
                    final bool canAdd =
                        rawInput.isNotEmpty &&
                        newNodeError == null &&
                        !state.isAddingNode &&
                        !isBusy;
                    final NodeChainIdMismatchPrompt? mismatch =
                        state.pendingChainIdMismatch;
                    final bool isEffectivelyDisconnected =
                        state.isDisconnected ||
                        (mismatch?.reconnectFailed ?? false);
                    final bool isReconnectAction =
                        isEffectivelyDisconnected &&
                        state.selectedNode == state.confirmedNode;
                    final bool showConfirmOrReconnect =
                        state.selectedNode.isNotEmpty &&
                        (state.selectedNode != state.confirmedNode ||
                            isEffectivelyDisconnected);
                    final bool chainIdMatches =
                        state.clientChainId == state.connectedNodeChainId;
                    final String displayedConfirmedNode = _displaySafeNodeUrl(
                      state.confirmedNode,
                    );

                    if (!_probeSchedulePending &&
                        !_nodeListsMatch(state.nodes, _lastProbedNodes)) {
                      _probeSchedulePending = true;
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        _probeSchedulePending = false;
                        if (!mounted) {
                          return;
                        }
                        final List<String> latestNodes = context
                            .read<NodeManagementBloc>()
                            .state
                            .nodes;
                        if (!_nodeListsMatch(latestNodes, _lastProbedNodes)) {
                          _triggerProbes(latestNodes);
                        }
                      });
                    }

                    return ListView(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                      children: <Widget>[
                        SyriusCard(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              Row(
                                children: <Widget>[
                                  Expanded(
                                    child: Text(
                                      context.l10n.node.toUpperCase(),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: tokens.microLabelStyle(),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      maxWidth: 220,
                                    ),
                                    child: SyriusStatusBadge(
                                      key: const Key(
                                        'mobile_node_status_badge',
                                      ),
                                      label: isEffectivelyDisconnected
                                          ? context.l10n.disconnectedFromNode
                                          : context.l10n.connected,
                                      tone: isEffectivelyDisconnected
                                          ? SyriusBadgeTone.error
                                          : SyriusBadgeTone.success,
                                      leadingDot: true,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Text(
                                displayedConfirmedNode.isNotEmpty
                                    ? displayedConfirmedNode
                                    : context.l10n.waitingForNode,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: tokens.monoStyle(
                                  fontWeight: FontWeight.w600,
                                  color: tokens.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                chainIdMatches
                                    ? '${context.l10n.chainIdentifier}: '
                                          '${state.connectedNodeChainId}'
                                    : context.l10n.chainAndClientNumber(
                                        state.connectedNodeChainId,
                                        state.clientChainId,
                                      ),
                                key: const Key('mobile_node_chain_id_text'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: tokens.monoStyle(
                                  fontSize: 11.5,
                                  color: chainIdMatches
                                      ? tokens.textSecondary
                                      : tokens.warning,
                                ),
                              ),
                              if (!chainIdMatches) ...<Widget>[
                                const SizedBox(height: 10),
                                Container(
                                  key: const Key(
                                    'mobile_node_chain_mismatch_banner',
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    color: tokens.warningSurface,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: tokens.warningBorder,
                                    ),
                                  ),
                                  child: Row(
                                    children: <Widget>[
                                      Icon(
                                        Icons.warning_amber_rounded,
                                        size: 16,
                                        color: tokens.warning,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          context.l10n
                                              .clientChainDiffersFromNode(
                                                state.clientChainId,
                                                state.connectedNodeChainId,
                                              ),
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: tokens.textPrimary,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        if (mismatch != null &&
                            mismatch.reconnectFailed) ...<Widget>[
                          const SizedBox(height: 12),
                          _buildReconnectRetryBanner(
                            context,
                            tokens,
                            state,
                            mismatch,
                          ),
                        ],
                        const SizedBox(height: 12),
                        SyriusCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  16,
                                  12,
                                  16,
                                  12,
                                ),
                                child: Text(
                                  context.l10n.nodeSelection,
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                    color: tokens.textPrimary,
                                  ),
                                ),
                              ),
                              const SyriusDivider(),
                              if (state.nodes.isEmpty)
                                Padding(
                                  padding: const EdgeInsets.all(16),
                                  child: Text(
                                    context.l10n.selectRemoteNodeExplanation,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: tokens.textMuted,
                                    ),
                                  ),
                                )
                              else
                                for (
                                  int i = 0;
                                  i < state.nodes.length;
                                  i++
                                ) ...<Widget>[
                                  if (i > 0) const SyriusDivider(),
                                  _buildNodeRow(
                                    context,
                                    tokens,
                                    bloc,
                                    state,
                                    i,
                                  ),
                                ],
                              if (showConfirmOrReconnect) ...<Widget>[
                                const SyriusDivider(),
                                Padding(
                                  padding: const EdgeInsets.all(14),
                                  child: SyriusGradientButton(
                                    key: isReconnectAction
                                        ? const Key(
                                            'mobile_reconnect_node_button',
                                          )
                                        : const Key(
                                            'mobile_confirm_node_button',
                                          ),
                                    label: isReconnectAction
                                        ? context.l10n.reconnect
                                        : context.l10n.confirmNode,
                                    height: 42,
                                    expanded: true,
                                    isLoading: state.isConfirmingNode,
                                    onPressed: isBusy
                                        ? null
                                        : () => _confirmSelectedNode(
                                            context,
                                            state.selectedNode,
                                          ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                        SyriusCard(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              Text(
                                context.l10n.addNode,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: tokens.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 10),
                              TextField(
                                key: const Key('mobile_add_node_field'),
                                controller: _newNodeController,
                                style: tokens.monoStyle(
                                  fontSize: 12.5,
                                  color: tokens.textPrimary,
                                ),
                                onChanged: (_) => setState(() {}),
                                decoration: InputDecoration(
                                  filled: true,
                                  fillColor: tokens.surfaceElevated,
                                  hintText: context.l10n.nodeAddressWithPort,
                                  errorText: newNodeError,
                                  errorMaxLines: 2,
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 12,
                                  ),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10),
                                    borderSide: BorderSide(
                                      color: tokens.border,
                                    ),
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10),
                                    borderSide: BorderSide(
                                      color: tokens.borderStrong,
                                    ),
                                  ),
                                  errorBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10),
                                    borderSide: BorderSide(color: tokens.error),
                                  ),
                                  focusedErrorBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10),
                                    borderSide: BorderSide(color: tokens.error),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 12),
                              SyriusPillButton(
                                key: const Key('mobile_add_node_button'),
                                label: context.l10n.addNode,
                                icon: Icons.add_rounded,
                                height: 40,
                                isLoading: state.isAddingNode,
                                onPressed: canAdd
                                    ? () => _addCustomNode(context)
                                    : null,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                        _buildClientChainIdCard(context, tokens, bloc, state),
                        if (_tryReadPeersBloc(context) != null) ...<Widget>[
                          const SizedBox(height: 12),
                          _buildPeersCard(
                            context,
                            tokens,
                            _tryReadPeersBloc(context)!,
                          ),
                        ],
                      ],
                    );
                  },
                ),
              ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildClientChainIdCard(
    BuildContext context,
    SyriusThemeTokens tokens,
    NodeManagementBloc bloc,
    NodeManagementState state,
  ) {
    final int clientChainId = state.clientChainId;
    final bool followsNode = clientChainId == state.connectedNodeChainId;
    final bool isBusy = state.isNodeOperationInProgress;
    final bool showCustomId =
        _customChainIdOpen || !_kPresetChainIds.contains(clientChainId);
    return SyriusCard(
      key: const Key('mobile_client_chain_id_card'),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  context.l10n.chainIdentifier,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: tokens.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  followsNode
                      ? context.l10n.followsTheNode(state.clientChainId)
                      : '${state.clientChainId} · '
                            '${state.connectedNodeChainId}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tokens.monoStyle(
                    fontSize: 11.5,
                    color: followsNode ? tokens.textMuted : tokens.warning,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SyriusSegmentedControl<int>(
                key: const Key('mobile_chain_id_control'),
                compact: true,
                enabled: !isBusy,
                selected: showCustomId ? _kCustomChainOption : clientChainId,
                onChanged: (int option) {
                  setState(
                    () => _customChainIdOpen = option == _kCustomChainOption,
                  );
                  if (option != _kCustomChainOption) {
                    _applyChainId(context, bloc, state, option);
                  }
                },
                options: <SyriusSegmentOption<int>>[
                  for (final int chainId in _kPresetChainIds)
                    SyriusSegmentOption<int>(
                      value: chainId,
                      label: context.l10n.chainNumber(chainId),
                    ),
                  SyriusSegmentOption<int>(
                    value: _kCustomChainOption,
                    label: context.l10n.custom,
                  ),
                ],
              ),
            ),
          ),
          if (showCustomId) ...<Widget>[
            const SizedBox(height: 10),
            _buildCustomChainIdRow(context, tokens, bloc, state),
          ],
          if (!followsNode) ...<Widget>[
            const SizedBox(height: 10),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: SyriusPillButton(
                key: const Key('mobile_chain_follow_node_button'),
                label: context.l10n.followNodeChain(state.connectedNodeChainId),
                compact: true,
                onPressed: isBusy
                    ? null
                    : () {
                        setState(() => _customChainIdOpen = false);
                        _applyChainId(
                          context,
                          bloc,
                          state,
                          state.connectedNodeChainId,
                        );
                      },
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildCustomChainIdRow(
    BuildContext context,
    SyriusThemeTokens tokens,
    NodeManagementBloc bloc,
    NodeManagementState state,
  ) {
    final int? customId = int.tryParse(_customChainIdController.text.trim());
    final bool canApply =
        !state.isNodeOperationInProgress &&
        customId != null &&
        customId > 0 &&
        customId != state.clientChainId;
    void applyCustomId() {
      if (!canApply) {
        return;
      }
      setState(() => _customChainIdOpen = false);
      _applyChainId(context, bloc, state, customId);
      _customChainIdController.clear();
    }

    return Row(
      children: <Widget>[
        SizedBox(
          width: 112,
          height: 36,
          child: TextField(
            key: const Key('mobile_custom_chain_id_field'),
            controller: _customChainIdController,
            enabled: !state.isNodeOperationInProgress,
            keyboardType: TextInputType.number,
            inputFormatters: <TextInputFormatter>[
              FilteringTextInputFormatter.digitsOnly,
            ],
            style: tokens.monoStyle(
              fontSize: 12.5,
              color: tokens.textPrimary,
            ),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => applyCustomId(),
            decoration: InputDecoration(
              isDense: true,
              filled: true,
              fillColor: tokens.surfaceElevated,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 8,
              ),
              hintText: context.l10n.customId,
              hintStyle: TextStyle(
                fontSize: 12,
                color: tokens.textMuted,
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: tokens.border),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: tokens.borderStrong),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        SyriusPillButton(
          key: const Key('mobile_custom_chain_id_apply_button'),
          label: context.l10n.confirm,
          compact: true,
          onPressed: canApply ? applyCustomId : null,
        ),
      ],
    );
  }

  Widget _buildReconnectRetryBanner(
    BuildContext context,
    SyriusThemeTokens tokens,
    NodeManagementState state,
    NodeChainIdMismatchPrompt prompt,
  ) {
    final bool isBusy = state.isConfirmingNode || state.isConfirmingChainId;
    return SyriusCard(
      backgroundColor: tokens.errorSurface,
      borderColor: tokens.errorBorder,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            context.l10n.couldNotReconnectToNode(
              _displaySafeNodeUrl(prompt.previousNode),
            ),
            style: TextStyle(fontSize: 12.5, color: tokens.error),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              SyriusPillButton(
                label: context.l10n.reconnect,
                compact: true,
                onPressed: isBusy
                    ? null
                    : () {
                        context.read<NodeManagementBloc>().add(
                          NodeManagementChainIdMismatchResolved(
                            proceed: false,
                            connectionFailedTitle:
                                context.l10n.connectionFailed,
                            connectionUnavailableMessage: context.l10n
                                .connectionCouldNotBeEstablished(
                                  _displaySafeNodeUrl(prompt.previousNode),
                                ),
                          ),
                        );
                      },
              ),
              SyriusPillButton(
                label: context.l10n.proceedAnyway,
                compact: true,
                destructive: true,
                onPressed: isBusy
                    ? null
                    : () {
                        context.read<NodeManagementBloc>().add(
                          NodeManagementChainIdMismatchResolved(
                            proceed: true,
                            connectionFailedTitle:
                                context.l10n.connectionFailed,
                            connectionUnavailableMessage: context.l10n
                                .connectionCouldNotBeEstablished(
                                  _displaySafeNodeUrl(prompt.node),
                                ),
                          ),
                        );
                      },
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPeersCard(
    BuildContext context,
    SyriusThemeTokens tokens,
    PeersBloc peersBloc,
  ) {
    return BlocBuilder<PeersBloc, PeersState>(
      bloc: peersBloc,
      builder: (BuildContext context, PeersState peersState) {
        final List<Peer> peers = peersState is PeersPopulated
            ? peersState.peers
            : const <Peer>[];
        return SyriusCard(
          key: const Key('mobile_node_peers_card'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Material(
                type: MaterialType.transparency,
                child: ListTile(
                  key: const Key('mobile_node_peers_toggle'),
                  title: Row(
                    children: <Widget>[
                      Text(
                        context.l10n.peers,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: tokens.textPrimary,
                        ),
                      ),
                      const SizedBox(width: 8),
                      SyriusStatusBadge(label: '${peers.length}'),
                    ],
                  ),
                  trailing: Icon(
                    _peersExpanded
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    size: 18,
                    color: tokens.textMuted,
                  ),
                  onTap: () {
                    final bool next = !_peersExpanded;
                    setState(() => _peersExpanded = next);
                    if (next &&
                        (peersState is PeersInitial ||
                            peersState is PeersFailure)) {
                      peersBloc.add(const PeersRequested(reset: true));
                    }
                  },
                ),
              ),
              if (_peersExpanded) ...<Widget>[
                const SyriusDivider(),
                if (peersState is PeersLoading)
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Center(
                      child: SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  )
                else if (peersState is PeersFailure)
                  Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text(
                      peersState.exception.localizedMessage(context.l10n),
                      style: TextStyle(fontSize: 12, color: tokens.error),
                    ),
                  )
                else if (peers.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(14),
                    child: Text(
                      context.l10n.noResults,
                      style: TextStyle(fontSize: 12.5, color: tokens.textMuted),
                    ),
                  )
                else
                  for (int i = 0; i < peers.length; i++) ...<Widget>[
                    if (i > 0) const SyriusDivider(),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            peers[i].ip,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: tokens.monoStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: tokens.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            peers[i].publicKey,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: tokens.monoStyle(
                              fontSize: 11,
                              color: tokens.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildNodeRow(
    BuildContext context,
    SyriusThemeTokens tokens,
    NodeManagementBloc bloc,
    NodeManagementState state,
    int index,
  ) {
    final String node = state.nodes[index];
    final String safeNode = _displaySafeNodeUrl(node);
    final bool isSelected = node == state.selectedNode;
    final bool isConfirmed = node == state.confirmedNode;
    final bool isBusy = state.isConfirmingNode || state.isConfirmingChainId;
    final bool isEffectivelyDisconnected =
        state.isDisconnected ||
        (state.pendingChainIdMismatch?.reconnectFailed ?? false);
    final bool isCustom =
        !bloc.isDefaultNode(node) && !bloc.isCommunityNode(node);
    final MobileNodeProbeResult? probe = _probes[node];
    final String? probeSubtitle = probe == null
        ? null
        : probe.reachable
        ? <String>[
            if (probe.latencyMs != null) '${probe.latencyMs} ms',
            if (probe.chainId != null)
              context.l10n.chainNumber(probe.chainId!),
          ].join(' · ')
        : context.l10n.offline;

    return InkWell(
      onTap: isBusy
          ? null
          : () {
              if (!isSelected) {
                bloc.add(NodeManagementNodeSelected(node: node));
              }
              if (isConfirmed && isEffectivelyDisconnected) {
                _confirmSelectedNode(context, node);
              }
            },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: <Widget>[
            Icon(
              isSelected
                  ? Icons.radio_button_checked_rounded
                  : Icons.radio_button_off_rounded,
              size: 18,
              color: isSelected ? tokens.znnGreen : tokens.textMuted,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    safeNode,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: tokens.monoStyle(
                      fontSize: 12.5,
                      fontWeight: isConfirmed
                          ? FontWeight.w600
                          : FontWeight.w400,
                      color: tokens.textPrimary,
                    ),
                  ),
                  if (bloc.isCommunityNode(node) || probeSubtitle != null)
                    Text(
                      <String>[
                        if (bloc.isCommunityNode(node))
                          context.l10n.communityNode,
                        if (probeSubtitle != null && probeSubtitle.isNotEmpty)
                          probeSubtitle,
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: tokens.monoStyle(
                        fontSize: 11,
                        color: probe != null && !probe.reachable
                            ? tokens.error
                            : tokens.textMuted,
                      ),
                    ),
                  if (state.editNodeErrorTarget == node &&
                      state.editNodeError != null &&
                      state.editNodeError!.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        state.editNodeError!,
                        key: Key('mobile_node_edit_error_$index'),
                        style: TextStyle(fontSize: 11.5, color: tokens.error),
                      ),
                    ),
                ],
              ),
            ),
            if (isConfirmed) ...<Widget>[
              const SizedBox(width: 8),
              SyriusStatusBadge(
                label: context.l10n.active,
                tone: isEffectivelyDisconnected
                    ? SyriusBadgeTone.error
                    : SyriusBadgeTone.success,
              ),
            ],
            if (isCustom && !isConfirmed) ...<Widget>[
              const SizedBox(width: 4),
              IconButton(
                key: Key('mobile_edit_node_$index'),
                visualDensity: VisualDensity.compact,
                iconSize: 18,
                color: tokens.textSecondary,
                tooltip: context.l10n.editNode,
                onPressed: isBusy
                    ? null
                    : () => unawaited(
                        _showEditCustomNodeDialog(context, bloc, node),
                      ),
                icon: const Icon(Icons.edit_outlined),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                iconSize: 18,
                color: tokens.error,
                tooltip: context.l10n.deleteNode,
                onPressed: isBusy
                    ? null
                    : () {
                        bloc.add(
                          NodeManagementDeleteNodeRequested(
                            node: node,
                            errorTitle: context.l10n
                                .errorDeletingNodeFromDatabase(safeNode),
                          ),
                        );
                      },
                icon: const Icon(Icons.delete_outline_rounded),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _MobileEditCustomNodeDialog extends StatefulWidget {
  const _MobileEditCustomNodeDialog({required this._initialNode});

  final String _initialNode;

  @override
  State<_MobileEditCustomNodeDialog> createState() =>
      _MobileEditCustomNodeDialogState();
}

class _MobileEditCustomNodeDialogState
    extends State<_MobileEditCustomNodeDialog> {
  late final TextEditingController _ctrl = TextEditingController(
    text: widget._initialNode,
  );

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final String raw = _ctrl.text.trim();
    final String? err = raw.isNotEmpty
        ? validateMobileNodeUrl(raw, l10n: context.l10n)
        : null;
    final bool canSave = raw.isNotEmpty && err == null;
    return SyriusModalShell(
      title: context.l10n.editNode,
      actions: <Widget>[
        SyriusPillButton(
          label: context.l10n.cancel,
          onPressed: () => Navigator.of(context).pop(),
        ),
        SyriusGradientButton(
          key: const Key('mobile_edit_node_save_button'),
          label: context.l10n.save,
          height: 36,
          onPressed: canSave ? () => Navigator.of(context).pop(raw) : null,
        ),
      ],
      child: TextField(
        key: const Key('mobile_edit_node_field'),
        controller: _ctrl,
        autofocus: true,
        style: tokens.monoStyle(fontSize: 12.5, color: tokens.textPrimary),
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(
          filled: true,
          fillColor: tokens.surfaceElevated,
          hintText: context.l10n.nodeAddressWithPort,
          errorText: err,
          errorMaxLines: 2,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
        ),
      ),
    );
  }
}
