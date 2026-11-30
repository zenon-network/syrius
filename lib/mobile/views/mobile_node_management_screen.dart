import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:provider/single_child_widget.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';

/// Validates a custom node URL on mobile, requiring a secure `wss://` scheme
/// with an explicit port and rejecting insecure `ws://` URLs.
String? validateMobileNodeUrl(String? raw, {required AppLocalizations l10n}) {
  final String trimmed = raw?.trim() ?? '';
  if (trimmed.isEmpty) {
    return null;
  }
  if (trimmed.toLowerCase().startsWith('ws://')) {
    return l10n.nodeUrlMustUseWss;
  }
  final String? baseError = InputValidators.node(trimmed, l10n: l10n);
  if (baseError != null) {
    return baseError;
  }
  if (!trimmed.startsWith('wss://')) {
    return l10n.nodeUrlMustUseWss;
  }
  return null;
}

/// Touch-first mobile Node Management screen adapting the Syrius Settings Node
/// pane for remote `wss://` community and custom nodes.
class MobileNodeManagementScreen extends StatelessWidget {
  /// Creates a [MobileNodeManagementScreen].
  const MobileNodeManagementScreen({this.bloc, this.onNodeChanged, super.key});

  /// Optional injected BLoC for testing.
  final NodeManagementBloc? bloc;

  /// Optional callback invoked when a node switch is confirmed.
  final void Function(String node, int chainId)? onNodeChanged;

  @override
  Widget build(BuildContext context) {
    final NodeManagementBloc? injected = bloc;
    final Widget view = _MobileNodeManagementView(onNodeChanged: onNodeChanged);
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
  const _MobileNodeManagementView({this.onNodeChanged});

  final void Function(String node, int chainId)? onNodeChanged;

  @override
  State<_MobileNodeManagementView> createState() =>
      _MobileNodeManagementViewState();
}

class _MobileNodeManagementViewState extends State<_MobileNodeManagementView> {
  final TextEditingController _newNodeController = TextEditingController();

  @override
  void dispose() {
    _newNodeController.dispose();
    super.dispose();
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
        prompt.node,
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
          (proceed ?? false) ? prompt.node : prompt.previousNode,
        ),
      ),
    );
  }

  void _confirmSelectedNode(BuildContext context, String node) {
    context.read<NodeManagementBloc>().add(
      NodeManagementConfirmNodeRequested(
        successTitle: context.l10n.connected,
        successDetails: context.l10n.successfullyConnectedToNode(node),
        connectionUnavailableMessage: context.l10n
            .connectionCouldNotBeEstablished(node),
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
              child: MultiBlocListener(
                listeners: <SingleChildWidget>[
                  BlocListener<NodeManagementBloc, NodeManagementState>(
                    listenWhen:
                        (NodeManagementState prev, NodeManagementState curr) =>
                            prev.nodeConfirmedNonce != curr.nodeConfirmedNonce,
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
                    final bool isReconnectAction =
                        state.isDisconnected &&
                        state.selectedNode == state.confirmedNode;
                    final bool showConfirmOrReconnect =
                        state.selectedNode.isNotEmpty &&
                        (state.selectedNode != state.confirmedNode ||
                            state.isDisconnected);

                    return ListView(
                      padding: EdgeInsets.fromLTRB(
                        12,
                        8,
                        12,
                        24 + MediaQuery.viewInsetsOf(context).bottom,
                      ),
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
                                      label: state.isDisconnected
                                          ? context.l10n.disconnectedFromNode
                                          : context.l10n.connected,
                                      tone: state.isDisconnected
                                          ? SyriusBadgeTone.error
                                          : SyriusBadgeTone.success,
                                      leadingDot: true,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Text(
                                state.confirmedNode.isNotEmpty
                                    ? state.confirmedNode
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
                                '${context.l10n.chainIdentifier}: '
                                '${state.connectedNodeChainId}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: tokens.monoStyle(
                                  fontSize: 11.5,
                                  color: tokens.textSecondary,
                                ),
                              ),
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
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        );
      },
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
            context.l10n.couldNotReconnectToNode(prompt.previousNode),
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
                                  prompt.previousNode,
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
                                .connectionCouldNotBeEstablished(prompt.node),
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

  Widget _buildNodeRow(
    BuildContext context,
    SyriusThemeTokens tokens,
    NodeManagementBloc bloc,
    NodeManagementState state,
    int index,
  ) {
    final String node = state.nodes[index];
    final bool isSelected = node == state.selectedNode;
    final bool isConfirmed = node == state.confirmedNode;
    final bool isBusy = state.isConfirmingNode || state.isConfirmingChainId;
    final bool isCustom =
        !bloc.isDefaultNode(node) && !bloc.isCommunityNode(node);

    return InkWell(
      onTap: isBusy
          ? null
          : () {
              if (!isSelected) {
                bloc.add(NodeManagementNodeSelected(node: node));
              }
              if (isConfirmed && state.isDisconnected) {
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
                    node,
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
                  if (bloc.isCommunityNode(node))
                    Text(
                      context.l10n.communityNode,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, color: tokens.textMuted),
                    ),
                ],
              ),
            ),
            if (isConfirmed) ...<Widget>[
              const SizedBox(width: 8),
              SyriusStatusBadge(
                label: context.l10n.active,
                tone: state.isDisconnected
                    ? SyriusBadgeTone.error
                    : SyriusBadgeTone.success,
              ),
            ],
            if (isCustom && !isConfirmed) ...<Widget>[
              const SizedBox(width: 4),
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
                                .errorDeletingNodeFromDatabase(node),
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
