part of '../settings_tab_child.dart';

// =============================================================================
// 2. NODE (Screen 30)
// =============================================================================

class _NodeProbeResult {
  const _NodeProbeResult({
    required this.reachable,
    this.latencyMs,
    this.chainId,
  });

  final bool reachable;
  final int? latencyMs;
  final int? chainId;
}

class _NodeSettingsPane extends StatefulWidget {
  const _NodeSettingsPane({
    required this.onNodeChangedCallback,
    this.loadChainIdOnMount = false,
  });

  final VoidCallback onNodeChangedCallback;
  final bool loadChainIdOnMount;

  @override
  State<_NodeSettingsPane> createState() => _NodeSettingsPaneState();
}

class _NodeSettingsPaneState extends State<_NodeSettingsPane> {
  static final NumberFormat _intFormat = NumberFormat.decimalPattern();
  static final DateFormat _releaseDateFormat = DateFormat('d MMM yyyy');
  static final DateFormat _checkedTimeFormat = DateFormat('d MMM, HH:mm');
  final TextEditingController _chainIdController = TextEditingController();
  final Map<String, _NodeProbeResult> _probes = <String, _NodeProbeResult>{};
  int _probeGeneration = 0;
  List<String> _lastProbedNodes = const <String>[];

  List<Spork>? _sporks;
  bool _loadingSporks = false;
  String? _sporksError;
  String? _activatingSporkId;

  @override
  void initState() {
    super.initState();
    NodeUtils.connectionStateListenable.addListener(_onNodeConnectionChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      final NodeManagementBloc nodeBloc = context.read<NodeManagementBloc>();
      if (widget.loadChainIdOnMount) {
        nodeBloc.add(const NodeManagementChainIdLoaded());
      }
      _triggerProbes(nodeBloc.state.nodes);
      final AppUiPreferencesNotifier prefs = context
          .read<AppUiPreferencesNotifier>();
      if (prefs.sporksMode != FeatureDisplayMode.off) {
        unawaited(_loadSporks());
      }
      final ReleaseUpdateService? releaseUpdates =
          Provider.of<ReleaseUpdateService?>(context, listen: false);
      if (prefs.autoCheckUpdates && releaseUpdates != null) {
        unawaited(releaseUpdates.checkNow());
      }
    });
  }

  @override
  void dispose() {
    NodeUtils.connectionStateListenable.removeListener(
      _onNodeConnectionChanged,
    );
    _probeGeneration++;
    _chainIdController.dispose();
    super.dispose();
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
    } on Object catch (_) {}
  }

  void _refreshNodeTelemetry(BuildContext context) {
    try {
      unawaited(context.read<NodeSyncStatusCubit>().resetForNodeSwitch());
    } on Object catch (_) {}
    try {
      context.read<AboutBloc>().add(const AboutRequested());
    } on Object catch (_) {}
    try {
      context.read<PeersBloc>().add(const PeersRequested(reset: true));
    } on Object catch (_) {}
    try {
      final AppUiPreferencesNotifier prefs = context
          .read<AppUiPreferencesNotifier>();
      if (prefs.sporksMode != FeatureDisplayMode.off) {
        unawaited(_loadSporks());
      }
    } on Object catch (_) {}
  }

  void _triggerProbes(List<String> nodes) {
    _lastProbedNodes = List<String>.from(nodes);
    if (WidgetsBinding.instance is! WidgetsFlutterBinding) {
      return;
    }
    final int gen = ++_probeGeneration;
    for (final String node in nodes) {
      unawaited(_probeSingleNode(node, gen));
    }
  }

  Future<void> _probeSingleNode(String node, int generation) async {
    final String url = node == kEmbeddedNode ? kLocalhostDefaultNodeUrl : node;
    final Uri? uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'ws' && uri.scheme != 'wss')) {
      if (mounted && generation == _probeGeneration) {
        setState(() {
          _probes[node] = const _NodeProbeResult(reachable: false);
        });
      }
      return;
    }

    WebSocket? socket;
    try {
      final Stopwatch sw = Stopwatch()..start();
      socket = await WebSocket.connect(
        url,
      ).timeout(const Duration(milliseconds: 2200));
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
          } on Object catch (_) {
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
      if (mounted && generation == _probeGeneration) {
        setState(() {
          _probes[node] = _NodeProbeResult(
            reachable: true,
            latencyMs: sw.elapsedMilliseconds.clamp(1, 9999),
            chainId: chainId,
          );
        });
      }
    } on Object catch (_) {
      if (mounted && generation == _probeGeneration) {
        setState(() {
          _probes[node] = const _NodeProbeResult(reachable: false);
        });
      }
    } finally {
      try {
        await socket?.close();
      } on Object catch (_) {}
    }
  }

  Future<void> _loadSporks() async {
    if (_loadingSporks) {
      return;
    }
    setState(() {
      _loadingSporks = true;
      _sporksError = null;
    });
    try {
      final Zenon? client = zenon;
      if (client == null) {
        throw Exception('Node client unavailable');
      }
      final SporkList result = await client.embedded.spork.getAll();
      if (mounted) {
        setState(() {
          _sporks = result.list;
          _loadingSporks = false;
        });
      }
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _sporksError = e.toString();
          _loadingSporks = false;
        });
      }
    }
  }

  Future<void> _confirmAndActivateSpork(
    BuildContext context,
    Spork spork,
  ) async {
    final String errorTitle = context.l10n.errorActivatingSpork;
    final bool? confirmed = await showSyriusBlurredDialog<bool>(
      context: context,
      maxWidth: 440,
      builder: (BuildContext ctx) => _ActivateSporkDialog(spork: spork),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    setState(() => _activatingSporkId = spork.id.toString());
    try {
      final AccountBlockTemplate block = zenon!.embedded.spork.activateSpork(
        spork.id,
      );
      await AccountBlockUtils().createAccountBlock(
        block,
        'activate spork ${spork.name}',
      );
      if (mounted) {
        unawaited(_loadSporks());
      }
    } on Object catch (e) {
      await NotificationUtils.sendNotificationError(e, errorTitle);
    } finally {
      if (mounted) {
        setState(() => _activatingSporkId = null);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final AppUiPreferencesNotifier uiPrefs = context
        .watch<AppUiPreferencesNotifier>();
    final ReleaseUpdateService? releaseUpdates =
        Provider.of<ReleaseUpdateService?>(context);

    if (uiPrefs.sporksMode != FeatureDisplayMode.off &&
        _sporks == null &&
        !_loadingSporks &&
        _sporksError == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(_loadSporks());
        }
      });
    }

    return MultiBlocListener(
      listeners: <SingleChildWidget>[
        BlocListener<NodeManagementBloc, NodeManagementState>(
          listenWhen: (NodeManagementState prev, NodeManagementState curr) =>
              prev.nodeConfirmedNonce != curr.nodeConfirmedNonce,
          listener: (BuildContext context, NodeManagementState curr) {
            _refreshNodeTelemetry(context);
            widget.onNodeChangedCallback();
            _triggerProbes(curr.nodes);
          },
        ),
        BlocListener<NodeManagementBloc, NodeManagementState>(
          listenWhen: (NodeManagementState prev, NodeManagementState curr) =>
              !listEquals(prev.nodes, curr.nodes),
          listener: (_, NodeManagementState curr) {
            if (!listEquals(_lastProbedNodes, curr.nodes)) {
              _triggerProbes(curr.nodes);
            }
          },
        ),
        BlocListener<NodeManagementBloc, NodeManagementState>(
          listenWhen: (NodeManagementState prev, NodeManagementState curr) =>
              prev.editNodeError != curr.editNodeError &&
              curr.editNodeError != null,
          listener: (BuildContext context, NodeManagementState state) {
            unawaited(
              NotificationUtils.sendNotificationError(
                state.editNodeError!,
                context.l10n.invalidNode,
              ),
            );
          },
        ),
        BlocListener<NodeManagementBloc, NodeManagementState>(
          listenWhen: (NodeManagementState prev, NodeManagementState curr) =>
              prev.pendingChainIdMismatch != curr.pendingChainIdMismatch &&
              curr.pendingChainIdMismatch != null &&
              !curr.pendingChainIdMismatch!.reconnectFailed,
          listener: (BuildContext context, NodeManagementState state) {
            unawaited(
              _showChainIdMismatchDialog(
                context,
                state.pendingChainIdMismatch!,
              ),
            );
          },
        ),
      ],
      child: BlocBuilder<NodeManagementBloc, NodeManagementState>(
        builder: (BuildContext context, NodeManagementState nodeState) {
          final NodeManagementBloc bloc = context.read<NodeManagementBloc>();
          final NodeChainIdMismatchPrompt? mismatch =
              nodeState.pendingChainIdMismatch;
          final bool reconnectFailed = mismatch?.reconnectFailed ?? false;
          final bool isNodeDisconnected =
              nodeState.isDisconnected || reconnectFailed;

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _buildNodesCard(
                context,
                tokens,
                bloc: bloc,
                nodeState: nodeState,
                mismatch: mismatch,
                reconnectFailed: reconnectFailed,
                isNodeDisconnected: isNodeDisconnected,
              ),
              const SizedBox(height: 14),
              _buildEmbeddedNodeCard(
                context,
                tokens,
                bloc: bloc,
                nodeState: nodeState,
                isUsingEmbeddedNode:
                    nodeState.confirmedNode == kEmbeddedNode &&
                    !isNodeDisconnected,
                releaseUpdates: releaseUpdates,
              ),
              const SizedBox(height: 12),
              _buildChainIdCard(context, tokens, bloc, nodeState),
              const SizedBox(height: 12),
              _buildPeersCard(context, tokens),
              if (uiPrefs.sporksMode != FeatureDisplayMode.off) ...<Widget>[
                const SizedBox(height: 12),
                _buildSporksCard(context, tokens),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _buildNodesCard(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required NodeManagementBloc bloc,
    required NodeManagementState nodeState,
    required NodeChainIdMismatchPrompt? mismatch,
    required bool reconnectFailed,
    required bool isNodeDisconnected,
  }) {
    return SyriusCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 14, 12),
            child: Row(
              children: <Widget>[
                Text(
                  context.l10n.nodes,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: tokens.textPrimary,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${nodeState.nodes.length}',
                  style: tokens.monoStyle(
                    fontSize: 12.5,
                    color: tokens.textMuted,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: _buildNodeStatusHeaderStats(
                        context,
                        tokens,
                        nodeState: nodeState,
                        isNodeDisconnected: isNodeDisconnected,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                SyriusPillButton(
                  label: context.l10n.addNode,
                  icon: Icons.add,
                  compact: true,
                  onPressed: () => unawaited(_showAddNodeDialog(context)),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: tokens.border),
          if (reconnectFailed && mismatch != null)
            _buildReconnectFailedBanner(
              context,
              tokens,
              bloc: bloc,
              nodeState: nodeState,
              mismatch: mismatch,
            )
          else if (nodeState.isDisconnected)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              decoration: BoxDecoration(
                color: tokens.errorSurface,
                border: Border(bottom: BorderSide(color: tokens.border)),
              ),
              child: Row(
                children: <Widget>[
                  Icon(Icons.cloud_off_rounded, size: 16, color: tokens.error),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      context.l10n.disconnectedFromNode,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: tokens.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              for (
                int index = 0;
                index < nodeState.nodes.length;
                index++
              ) ...<Widget>[
                if (index > 0) Divider(height: 1, color: tokens.border),
                _buildNodeRow(
                  context,
                  tokens,
                  bloc: bloc,
                  nodeState: nodeState,
                  node: nodeState.nodes[index],
                  isNodeDisconnected: isNodeDisconnected,
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildNodeStatusHeaderStats(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required NodeManagementState nodeState,
    required bool isNodeDisconnected,
  }) {
    return BlocBuilder<NodeSyncStatusCubit, NodeSyncStatusState>(
      builder: (_, NodeSyncStatusState sync) {
        return BlocBuilder<PeersBloc, PeersState>(
          builder: (_, PeersState peersState) {
            final SyncInfo? info = sync.data?.second;
            final int height = info?.currentHeight ?? 0;
            final int target = info?.targetHeight ?? 0;
            final bool isSynced =
                !isNodeDisconnected &&
                info != null &&
                (info.state == SyncState.syncDone ||
                    (target > 0 && height > 0 && (target - height).abs() < 20));
            final Color dotColor = isNodeDisconnected
                ? tokens.error
                : isSynced
                ? tokens.znnGreen
                : height > 0
                ? tokens.warning
                : tokens.textMuted;
            final String statusLabel = isNodeDisconnected
                ? context.l10n.offline
                : isSynced
                ? context.l10n.synced
                : height > 0
                ? context.l10n.syncing
                : context.l10n.offline;
            final int peerCount = isNodeDisconnected
                ? 0
                : (peersState is PeersPopulated ? peersState.peers.length : 0);
            final int nodeChainId = nodeState.connectedNodeChainId;
            final int clientChainId = nodeState.clientChainId;
            final bool chainMismatch = clientChainId != nodeChainId;

            return Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: dotColor,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  statusLabel,
                  style: TextStyle(fontSize: 12, color: tokens.textSecondary),
                ),
                const SizedBox(width: 14),
                Text(
                  '${context.l10n.momentum} ${_intFormat.format(height)}',
                  style: tokens.monoStyle(
                    fontSize: 11.5,
                    color: tokens.textSecondary,
                  ),
                ),
                const SizedBox(width: 14),
                Text(
                  '${context.l10n.peers} $peerCount',
                  style: tokens.monoStyle(
                    fontSize: 11.5,
                    color: tokens.textSecondary,
                  ),
                ),
                const SizedBox(width: 14),
                if (chainMismatch)
                  Tooltip(
                    message: context.l10n.clientChainDiffersFromNode(
                      clientChainId,
                      nodeChainId,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(
                          Icons.warning_amber_rounded,
                          size: 13,
                          color: tokens.warning,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          context.l10n.chainAndClientNumber(
                            nodeChainId,
                            clientChainId,
                          ),
                          style: tokens.monoStyle(
                            fontSize: 11.5,
                            color: tokens.warning,
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  Text(
                    context.l10n.chainNumber(nodeChainId),
                    style: tokens.monoStyle(
                      fontSize: 11.5,
                      color: tokens.textSecondary,
                    ),
                  ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildReconnectFailedBanner(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required NodeManagementBloc bloc,
    required NodeManagementState nodeState,
    required NodeChainIdMismatchPrompt mismatch,
  }) {
    final bool busy = nodeState.isNodeOperationInProgress;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      decoration: BoxDecoration(
        color: tokens.errorSurface,
        border: Border(bottom: BorderSide(color: tokens.border)),
      ),
      child: Row(
        children: <Widget>[
          Icon(Icons.error_outline_rounded, size: 16, color: tokens.error),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              context.l10n.couldNotReconnectToNode(mismatch.previousNode),
              style: TextStyle(fontSize: 12.5, color: tokens.textPrimary),
            ),
          ),
          const SizedBox(width: 10),
          SyriusPillButton(
            label: context.l10n.reconnect,
            compact: true,
            height: 28,
            onPressed: busy
                ? null
                : () =>
                      _resolveMismatch(context, bloc, mismatch, proceed: false),
          ),
          const SizedBox(width: 8),
          SyriusPillButton(
            label: context.l10n.proceedAnyway,
            compact: true,
            height: 28,
            onPressed: busy
                ? null
                : () =>
                      _resolveMismatch(context, bloc, mismatch, proceed: true),
          ),
        ],
      ),
    );
  }

  Widget _buildNodeRow(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required NodeManagementBloc bloc,
    required NodeManagementState nodeState,
    required String node,
    required bool isNodeDisconnected,
  }) {
    final bool isConfirmed = node == nodeState.confirmedNode;
    final bool isConnected = isConfirmed && !isNodeDisconnected;
    final bool isConnecting =
        nodeState.isConfirmingNode && nodeState.selectedNode == node;
    final bool isCustom =
        !bloc.isDefaultNode(node) && !bloc.isCommunityNode(node);
    final _NodeProbeResult? probe = _probes[node];
    final int? reportedChainId =
        probe?.chainId ?? (isConnected ? nodeState.connectedNodeChainId : null);
    final bool chainMismatch =
        reportedChainId != null && reportedChainId != nodeState.clientChainId;
    final String displayTitle = node == kEmbeddedNode
        ? context.l10n.embeddedNode
        : node;
    final String? subtitleUrl = node == kEmbeddedNode
        ? kLocalhostDefaultNodeUrl
        : null;
    final bool canTapConnect =
        !isConnected && !nodeState.isNodeOperationInProgress;

    return InkWell(
      onTap: canTapConnect ? () => _connectNode(context, bloc, node) : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
        child: Row(
          children: <Widget>[
            SyriusRadioDot(selected: isConfirmed),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    displayTitle,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      color: tokens.textPrimary,
                    ),
                  ),
                  if (subtitleUrl != null &&
                      subtitleUrl != displayTitle) ...<Widget>[
                    const SizedBox(height: 2),
                    Text(
                      subtitleUrl,
                      overflow: TextOverflow.ellipsis,
                      style: tokens.monoStyle(
                        fontSize: 11.5,
                        color: tokens.textMuted,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 78),
              child: Text(
                reportedChainId != null
                    ? context.l10n.chainNumber(reportedChainId)
                    : '—',
                style: tokens.monoStyle(
                  fontSize: 12,
                  color: chainMismatch ? tokens.warning : tokens.textSecondary,
                ),
              ),
            ),
            const SizedBox(width: 12),
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 112),
              child: Align(
                alignment: Alignment.centerLeft,
                child: isConnected
                    ? SyriusStatusBadge(
                        label: context.l10n.connected,
                        tone: SyriusBadgeTone.success,
                        icon: Icons.check,
                      )
                    : isConnecting
                    ? SyriusStatusBadge(
                        label: context.l10n.connecting,
                        tone: SyriusBadgeTone.info,
                      )
                    : probe == null
                    ? Text(
                        context.l10n.checking,
                        style: TextStyle(fontSize: 12, color: tokens.textMuted),
                      )
                    : probe.reachable
                    ? SyriusStatusBadge(
                        label: context.l10n.reachable,
                        icon: Icons.check,
                      )
                    : SyriusStatusBadge(
                        label: context.l10n.down,
                        tone: SyriusBadgeTone.error,
                        icon: Icons.close,
                      ),
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(
              width: 58,
              child: Text(
                probe != null && probe.reachable && probe.latencyMs != null
                    ? '${probe.latencyMs} ms'
                    : '',
                textAlign: TextAlign.right,
                style: tokens.monoStyle(fontSize: 12, color: tokens.textMuted),
              ),
            ),
            if (isCustom) ...<Widget>[
              const SizedBox(width: 6),
              IconButton(
                tooltip: context.l10n.edit,
                iconSize: 15,
                splashRadius: 16,
                color: tokens.textMuted,
                onPressed: () => unawaited(_showEditNodeDialog(context, node)),
                icon: const Icon(Icons.edit_outlined),
              ),
              IconButton(
                tooltip: context.l10n.delete,
                iconSize: 15,
                splashRadius: 16,
                color: tokens.textMuted,
                onPressed: () {
                  bloc.add(
                    NodeManagementDeleteNodeRequested(
                      node: node,
                      errorTitle: context.l10n.errorDeletingNodeFromDatabase(
                        node,
                      ),
                    ),
                  );
                },
                icon: const Icon(Icons.delete_outline),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
