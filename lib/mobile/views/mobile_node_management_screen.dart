import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';

/// Touch-first mobile Node Management screen adapting the Syrius Settings Node
/// pane for remote `wss://` community and custom nodes.
class MobileNodeManagementScreen extends StatelessWidget {
  /// Creates a [MobileNodeManagementScreen].
  const MobileNodeManagementScreen({this.bloc, super.key});

  /// Optional injected BLoC for testing.
  final NodeManagementBloc? bloc;

  @override
  Widget build(BuildContext context) {
    final NodeManagementBloc? injected = bloc;
    if (injected != null) {
      return BlocProvider<NodeManagementBloc>.value(
        value: injected,
        child: const _MobileNodeManagementView(),
      );
    }
    return BlocProvider<NodeManagementBloc>(
      create: (_) => NodeManagementBloc(
        checkChainIdMismatch: true,
        resetHtlcBlockHeightOnChange: false,
      )..add(const NodeManagementChainIdLoaded()),
      child: const _MobileNodeManagementView(),
    );
  }
}

class _MobileNodeManagementView extends StatefulWidget {
  const _MobileNodeManagementView();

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
          prompt.previousNode,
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
    if (InputValidators.node(raw) != null) {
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

    return Scaffold(
      backgroundColor: tokens.shellBackground,
      appBar: AppBar(
        backgroundColor: tokens.shellBackground,
        elevation: 0,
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
        child: BlocConsumer<NodeManagementBloc, NodeManagementState>(
          listener: (BuildContext context, NodeManagementState state) {
            if (state.nodeAddedNonce > 0 &&
                _newNodeController.text.isNotEmpty) {
              _newNodeController.clear();
            }
            final NodeChainIdMismatchPrompt? mismatch =
                state.pendingChainIdMismatch;
            if (mismatch != null) {
              unawaited(_showMismatchDialog(context, mismatch));
            }
          },
          builder: (BuildContext context, NodeManagementState state) {
            final NodeManagementBloc bloc = context.read<NodeManagementBloc>();
            final String? newNodeError = _newNodeController.text.isNotEmpty
                ? InputValidators.node(_newNodeController.text.trim())
                : null;
            final bool canAdd =
                _newNodeController.text.trim().isNotEmpty &&
                newNodeError == null &&
                !state.isAddingNode;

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
                          Text(
                            context.l10n.node.toUpperCase(),
                            style: tokens.microLabelStyle(),
                          ),
                          const Spacer(),
                          SyriusStatusBadge(
                            label: state.isDisconnected
                                ? context.l10n.disconnectedFromNode
                                : context.l10n.connected,
                            tone: state.isDisconnected
                                ? SyriusBadgeTone.error
                                : SyriusBadgeTone.success,
                            leadingDot: true,
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        state.confirmedNode.isNotEmpty
                            ? state.confirmedNode
                            : context.l10n.waitingForNode,
                        style: tokens.monoStyle(
                          fontWeight: FontWeight.w600,
                          color: tokens.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '${context.l10n.chainIdentifier}: '
                        '${state.connectedNodeChainId}',
                        style: tokens.monoStyle(
                          fontSize: 11.5,
                          color: tokens.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                SyriusCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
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
                          _buildNodeRow(context, tokens, bloc, state, i),
                        ],
                      if (state.selectedNode.isNotEmpty &&
                          state.selectedNode !=
                              state.confirmedNode) ...<Widget>[
                        const SyriusDivider(),
                        Padding(
                          padding: const EdgeInsets.all(14),
                          child: SyriusGradientButton(
                            label: context.l10n.confirmNode,
                            height: 42,
                            expanded: true,
                            isLoading: state.isConfirmingNode,
                            onPressed: state.isConfirmingNode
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
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 12,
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
                      const SizedBox(height: 12),
                      SyriusPillButton(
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
    final bool isCustom =
        !bloc.isDefaultNode(node) && !bloc.isCommunityNode(node);

    return InkWell(
      onTap: () => bloc.add(NodeManagementNodeSelected(node: node)),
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
                      style: TextStyle(fontSize: 11, color: tokens.textMuted),
                    ),
                ],
              ),
            ),
            if (isConfirmed)
              SyriusStatusBadge(
                label: context.l10n.active,
                tone: SyriusBadgeTone.success,
              ),
            if (isCustom && !isConfirmed)
              IconButton(
                visualDensity: VisualDensity.compact,
                iconSize: 18,
                color: tokens.error,
                tooltip: context.l10n.deleteNode,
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
                icon: const Icon(Icons.delete_outline_rounded),
              ),
          ],
        ),
      ),
    );
  }
}
