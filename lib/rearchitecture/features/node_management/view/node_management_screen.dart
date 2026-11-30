import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/node_management/node_management.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/notifications/notifications.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';

/// Full-screen reskinned node selection fallback shown when a wallet exists
/// without a configured node (`SplashDestination.nodeManagement`).
class NodeManagementScreen extends StatelessWidget {
  /// Creates a [NodeManagementScreen].
  const NodeManagementScreen({
    this._nodeConfirmationCallback,
    this._bloc,
    super.key,
  });

  /// Named route identifier for [NodeManagementScreen].
  static const String route = 'node-management-screen';

  final VoidCallback? _nodeConfirmationCallback;
  final NodeManagementBloc? _bloc;

  @override
  Widget build(BuildContext context) {
    final NodeManagementBloc? injected = _bloc;
    final Widget view = _View(
      nodeConfirmationCallback: _nodeConfirmationCallback,
    );
    if (injected != null) {
      return BlocProvider<NodeManagementBloc>.value(
        value: injected,
        child: view,
      );
    }

    return BlocProvider<NodeManagementBloc>(
      create: (_) => NodeManagementBloc(
        checkChainIdMismatch: false,
        resetHtlcBlockHeightOnChange: false,
      )..add(const NodeManagementChainIdLoaded()),
      child: view,
    );
  }
}

class _View extends StatefulWidget {
  const _View({this._nodeConfirmationCallback});

  final VoidCallback? _nodeConfirmationCallback;

  @override
  State<_View> createState() => _ViewState();
}

class _ViewState extends State<_View> {
  final TextEditingController _newNodeController = TextEditingController();
  final GlobalKey<FormState> _newNodeKey = GlobalKey<FormState>();

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;

    return Scaffold(
      body: SyriusAmbientBackdrop(
        child: SafeArea(
          child: MultiBlocListener(
            listeners: <BlocListener<NodeManagementBloc, NodeManagementState>>[
              BlocListener<NodeManagementBloc, NodeManagementState>(
                listenWhen:
                    (
                      NodeManagementState previous,
                      NodeManagementState current,
                    ) =>
                        previous.nodeConfirmedNonce !=
                        current.nodeConfirmedNonce,
                listener: (BuildContext context, _) {
                  final VoidCallback? callback =
                      widget._nodeConfirmationCallback;
                  if (callback != null) {
                    callback();
                  } else {
                    Navigator.of(
                      context,
                      rootNavigator: true,
                    ).pushReplacementNamed(MainAppContainer.route);
                  }
                },
              ),
              BlocListener<NodeManagementBloc, NodeManagementState>(
                listenWhen:
                    (
                      NodeManagementState previous,
                      NodeManagementState current,
                    ) => previous.nodeAddedNonce != current.nodeAddedNonce,
                listener: (_, _) {
                  _newNodeController.clear();
                  _newNodeKey.currentState?.reset();
                  setState(() {});
                },
              ),
            ],
            child: BlocBuilder<NodeManagementBloc, NodeManagementState>(
              builder: (BuildContext context, NodeManagementState state) {
                final bool isCompact = MediaQuery.sizeOf(context).width < 720;
                return Center(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.all(isCompact ? 16 : 24),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 660),
                      child: SyriusCard(
                        bordered: true,
                        borderRadius: 12,
                        padding: EdgeInsets.fromLTRB(
                          isCompact ? 18 : 28,
                          isCompact ? 20 : 24,
                          isCompact ? 18 : 28,
                          isCompact ? 20 : 26,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            const NotificationWidget(),
                            Text(
                              context.l10n.nodeManagement,
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w600,
                                color: tokens.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              platformCapabilities.supportsEmbeddedNode
                                  ? context.l10n.embeddedNodeSyncExplanation
                                  : context.l10n.selectRemoteNodeExplanation,
                              style: TextStyle(
                                fontSize: 13.5,
                                color: tokens.textSecondary,
                              ),
                            ),
                            const SizedBox(height: 18),
                            Text(
                              context.l10n.nodeSelection.toUpperCase(),
                              style: tokens.microLabelStyle(),
                            ),
                            const SizedBox(height: 8),
                            _buildNodeList(context, tokens, state),
                            const SizedBox(height: 16),
                            Divider(height: 1, color: tokens.border),
                            const SizedBox(height: 12),
                            _buildAutoReceiveRow(context, tokens, state),
                            const SizedBox(height: 12),
                            Divider(height: 1, color: tokens.border),
                            const SizedBox(height: 14),
                            Text(
                              context.l10n.addNode.toUpperCase(),
                              style: tokens.microLabelStyle(),
                            ),
                            const SizedBox(height: 8),
                            _buildAddNodeRow(context, state),
                            const SizedBox(height: 22),
                            Align(
                              alignment: Alignment.centerRight,
                              child: SyriusGradientButton(
                                label: context.l10n.continueText,
                                isLoading: state.isConfirmingNode,
                                onPressed: state.isConfirmingNode
                                    ? null
                                    : () =>
                                          _onConfirmNodePressed(context, state),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildNodeList(
    BuildContext context,
    SyriusThemeTokens tokens,
    NodeManagementState state,
  ) {
    final NodeManagementBloc bloc = context.read<NodeManagementBloc>();

    return Container(
      decoration: BoxDecoration(
        color: tokens.surfaceSubtle,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: tokens.border),
      ),
      child: Column(
        children: <Widget>[
          for (int i = 0; i < state.nodes.length; i++) ...<Widget>[
            if (i > 0) Divider(height: 1, color: tokens.border),
            _buildNodeRow(context, tokens, bloc, state, state.nodes[i]),
          ],
        ],
      ),
    );
  }

  Widget _buildNodeRow(
    BuildContext context,
    SyriusThemeTokens tokens,
    NodeManagementBloc bloc,
    NodeManagementState state,
    String node,
  ) {
    final bool selected = state.selectedNode == node;
    final bool isEmbedded = node == kEmbeddedNode;
    final bool isCustomNode =
        !bloc.isDefaultNode(node) && !bloc.isCommunityNode(node);
    final String? editError = state.editNodeErrorTarget == node
        ? state.editNodeError
        : null;

    return InkWell(
      onTap: () => bloc.add(NodeManagementNodeSelected(node: node)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Row(
          children: <Widget>[
            SyriusRadioDot(selected: selected),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    isEmbedded ? context.l10n.embeddedNode : node,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                      color: tokens.textPrimary,
                    ),
                  ),
                  if (isEmbedded)
                    Text(
                      kLocalhostDefaultNodeUrl,
                      style: tokens.monoStyle(
                        fontSize: 11.5,
                        color: tokens.textMuted,
                      ),
                    ),
                  if (editError != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(
                        editError,
                        style: TextStyle(fontSize: 11.5, color: tokens.error),
                      ),
                    ),
                ],
              ),
            ),
            if (isCustomNode) ...<Widget>[
              IconButton(
                key: Key('node_management_edit_$node'),
                tooltip: context.l10n.editNode,
                icon: Icon(
                  Icons.edit_outlined,
                  size: 16,
                  color: tokens.textMuted,
                ),
                onPressed: state.editingNode == node
                    ? null
                    : () => unawaited(_onEditNodePressed(context, bloc, node)),
              ),
              IconButton(
                key: Key('node_management_delete_$node'),
                tooltip: context.l10n.deleteNode,
                icon: Icon(
                  Icons.delete_outline_rounded,
                  size: 16,
                  color: tokens.textMuted,
                ),
                onPressed: () =>
                    unawaited(_onDeleteNodePressed(context, bloc, node)),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _onEditNodePressed(
    BuildContext context,
    NodeManagementBloc bloc,
    String node,
  ) async {
    final String? updatedNode = await showSyriusBlurredDialog<String>(
      context: context,
      maxWidth: 460,
      builder: (BuildContext dialogContext) =>
          _EditNodeDialog(initialNode: node),
    );
    if (updatedNode == null || updatedNode == node || !context.mounted) {
      return;
    }
    bloc.add(
      NodeManagementEditNodeRequested(
        oldNode: node,
        newNode: updatedNode,
        emptyErrorMessage: context.l10n.nodeAddressCannotBeEmpty,
        tooLongErrorMessage: context.l10n.nodeHasTooManyCharacters(
          kAddressLabelMaxLength,
        ),
        duplicateErrorMessage: context.l10n.nodeAlreadyExists,
        errorTitle: context.l10n.somethingWentWrong,
      ),
    );
  }

  Future<void> _onDeleteNodePressed(
    BuildContext context,
    NodeManagementBloc bloc,
    String node,
  ) async {
    final bool? confirmed = await showSyriusConfirmDialog(
      context: context,
      title: context.l10n.deleteNode,
      description: context.l10n.deleteNodeConfirmation(node),
      confirmLabel: context.l10n.delete,
      destructive: true,
      leadingIcon: Icons.delete_outline_rounded,
      confirmKey: const Key('delete_node_confirm_button'),
      cancelKey: const Key('delete_node_cancel_button'),
    );
    if (confirmed != true || !context.mounted) {
      return;
    }
    bloc.add(
      NodeManagementDeleteNodeRequested(
        node: node,
        errorTitle: context.l10n.errorDeletingNodeFromDatabase(node),
      ),
    );
  }

  Widget _buildAutoReceiveRow(
    BuildContext context,
    SyriusThemeTokens tokens,
    NodeManagementState state,
  ) {
    return Row(
      children: <Widget>[
        Expanded(
          child: Text(
            context.l10n.automaticallyReceiveTransactions,
            style: TextStyle(fontSize: 13.5, color: tokens.textPrimary),
          ),
        ),
        Switch(
          value: state.autoReceive,
          onChanged: (bool enabled) {
            final String status = enabled
                ? context.l10n.enabled
                : context.l10n.disabled;
            context.read<NodeManagementBloc>().add(
              NodeManagementAutoReceiveToggled(
                enabled: enabled,
                notificationTitle: context.l10n.autoReceiverStatus(status),
                notificationDetails: context.l10n.autoReceiverPreferenceStatus(
                  status,
                ),
                errorTitle: context.l10n.errorSettingAutoReceivePreference,
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _buildAddNodeRow(BuildContext context, NodeManagementState state) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Expanded(
          child: Form(
            key: _newNodeKey,
            autovalidateMode: AutovalidateMode.onUserInteraction,
            child: InputField(
              controller: _newNodeController,
              hintText: context.l10n.nodeAddressWithPort,
              onSubmitted: (_) {
                if (_isNewNodeValid()) {
                  _onAddNodePressed(context);
                }
              },
              onChanged: (_) => setState(() {}),
              validator: (String? value) =>
                  InputValidators.node(value, l10n: context.l10n),
            ),
          ),
        ),
        const SizedBox(width: 10),
        SyriusPillButton(
          label: context.l10n.addNode,
          icon: Icons.add_rounded,
          isLoading: state.isAddingNode,
          height: 44,
          onPressed: _isNewNodeValid() && !state.isAddingNode
              ? () => _onAddNodePressed(context)
              : null,
        ),
      ],
    );
  }

  bool _isNewNodeValid() =>
      InputValidators.node(_newNodeController.text) == null;

  void _onAddNodePressed(BuildContext context) {
    final String node = _newNodeController.text;
    context.read<NodeManagementBloc>().add(
      NodeManagementAddNodeRequested(
        node: node,
        duplicateDetails: context.l10n.nodeAlreadyExistsNamed(node),
        duplicateTitle: context.l10n.nodeAlreadyExists,
        successTitle: context.l10n.successfullyAddedNode(node),
        successDetails: context.l10n.successfullyAddedNode(node),
        errorTitle: context.l10n.errorAddingNewNode,
      ),
    );
  }

  void _onConfirmNodePressed(BuildContext context, NodeManagementState state) {
    final String selected = state.selectedNode;
    context.read<NodeManagementBloc>().add(
      NodeManagementConfirmNodeRequested(
        successTitle: context.l10n.successfullyConnectedToNode(selected),
        successDetails: context.l10n.successfullyConnectedToNode(selected),
        connectionUnavailableMessage: context.l10n
            .connectionCouldNotBeEstablished(selected),
        connectionFailedTitle: context.l10n.connectionFailed,
      ),
    );
  }

  @override
  void dispose() {
    _newNodeController.dispose();
    super.dispose();
  }
}

class _EditNodeDialog extends StatefulWidget {
  const _EditNodeDialog({required this.initialNode});

  final String initialNode;

  @override
  State<_EditNodeDialog> createState() => _EditNodeDialogState();
}

class _EditNodeDialogState extends State<_EditNodeDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialNode,
  );
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();

  bool get _isValid {
    final String trimmed = _controller.text.trim();
    return trimmed.isNotEmpty && InputValidators.node(trimmed) == null;
  }

  void _submit() {
    if (_formKey.currentState?.validate() ?? false) {
      Navigator.of(context).pop(_controller.text.trim());
    }
  }

  @override
  Widget build(BuildContext context) {
    return SyriusModalShell(
      title: context.l10n.editNode,
      actions: <Widget>[
        SyriusPillButton(
          key: const Key('edit_node_cancel_button'),
          label: context.l10n.cancel,
          onPressed: () => Navigator.of(context).pop(),
        ),
        SyriusGradientButton(
          key: const Key('edit_node_save_button'),
          label: context.l10n.save,
          height: 38,
          onPressed: _isValid ? _submit : null,
        ),
      ],
      child: Form(
        key: _formKey,
        autovalidateMode: AutovalidateMode.onUserInteraction,
        child: InputField(
          key: const Key('edit_node_input_field'),
          controller: _controller,
          hintText: context.l10n.nodeAddressWithPort,
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) {
            if (_isValid) {
              _submit();
            }
          },
          validator: (String? value) =>
              InputValidators.node(value?.trim(), l10n: context.l10n),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }
}
