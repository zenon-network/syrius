part of '../settings_tab_child.dart';

extension _NodeSettingsPaneDialogs on _NodeSettingsPaneState {
  Future<void> _showAddNodeDialog(BuildContext context) async {
    final NodeManagementBloc bloc = context.read<NodeManagementBloc>();
    await showSyriusBlurredDialog<void>(
      context: context,
      maxWidth: 420,
      builder: (_) => _AddNodeDialog(bloc: bloc),
    );
  }

  Future<void> _showEditNodeDialog(BuildContext context, String oldNode) async {
    final NodeManagementBloc bloc = context.read<NodeManagementBloc>();
    await showSyriusBlurredDialog<void>(
      context: context,
      maxWidth: 420,
      builder: (_) => _EditNodeDialog(oldNode: oldNode, bloc: bloc),
    );
  }

  Future<void> _showChainIdMismatchDialog(
    BuildContext context,
    NodeChainIdMismatchPrompt prompt,
  ) async {
    final bool proceed = await showWarningDialog(
      context: context,
      title: context.l10n.chainIdentifierMismatch,
      buttonText: context.l10n.proceedAnyway,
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
        proceed: proceed,
        connectionFailedTitle: context.l10n.connectionFailed,
        connectionUnavailableMessage: context.l10n
            .connectionCouldNotBeEstablished(
              proceed ? prompt.node : prompt.previousNode,
            ),
      ),
    );
  }

  void _resolveMismatch(
    BuildContext context,
    NodeManagementBloc bloc,
    NodeChainIdMismatchPrompt mismatch, {
    required bool proceed,
  }) {
    final String targetNode = proceed ? mismatch.node : mismatch.previousNode;
    bloc.add(
      NodeManagementChainIdMismatchResolved(
        proceed: proceed,
        connectionFailedTitle: context.l10n.connectionFailed,
        connectionUnavailableMessage: context.l10n
            .connectionCouldNotBeEstablished(targetNode),
      ),
    );
  }

  void _connectNode(
    BuildContext context,
    NodeManagementBloc bloc,
    String node,
  ) {
    bloc
      ..add(NodeManagementNodeSelected(node: node))
      ..add(
        NodeManagementConfirmNodeRequested(
          successTitle: context.l10n.successfullyConnectedToNode(node),
          successDetails: context.l10n.successfullyConnectedToNode(node),
          connectionUnavailableMessage: context.l10n
              .connectionCouldNotBeEstablished(node),
          connectionFailedTitle: context.l10n.connectionFailed,
        ),
      );
  }

  bool _willTargetChainRewriteConfig(
    NodeManagementState nodeState,
    int targetChainId, {
    EmbeddedNodeChainConfig? configOverride,
    EmbeddedNodeExternalConfigInfo? externalConfigOverride,
  }) {
    if (targetChainId != kChainIdDefaultValue) {
      return true;
    }
    final EmbeddedNodeChainConfig targetConfig =
        configOverride ??
        (targetChainId == nodeState.clientChainId
            ? nodeState.embeddedChainConfig
            : EmbeddedNodeStorage.getChainConfig(targetChainId));
    final EmbeddedNodeExternalConfigInfo externalConfig =
        externalConfigOverride ?? nodeState.embeddedExternalConfig;
    return !targetConfig.isEmpty || externalConfig.isSyriusManaged;
  }

  Future<void> _applyChainId(
    BuildContext context,
    NodeManagementBloc bloc,
    NodeManagementState nodeState,
    int nextId,
  ) async {
    if (nextId <= 0 || nextId == nodeState.clientChainId) {
      return;
    }
    if (nodeState.confirmedNode == kEmbeddedNode &&
        nodeState.embeddedExternalConfig.requiresConfirmationBeforeRewrite &&
        _willTargetChainRewriteConfig(nodeState, nextId)) {
      final bool approved = await _confirmApproveExternalConfig(
        context,
        bloc,
        nodeState.embeddedExternalConfig,
      );
      if (!approved || !context.mounted) {
        return;
      }
    }
    bloc.add(
      NodeManagementChainIdChanged(
        newChainId: nextId,
        successTitle: context.l10n.changedClientChainIdentifier(nextId),
        successDetails: context.l10n.changedClientChainIdentifierFromTo(
          nodeState.clientChainId,
          nextId,
        ),
        errorTitle: context.l10n.errorSettingClientChainIdentifier,
        connectionUnavailableMessage: context.l10n
            .connectionCouldNotBeEstablished(kEmbeddedNode),
      ),
    );
  }

  Future<void> _openEmbeddedDataPath(
    BuildContext context,
    String dataPath,
  ) async {
    final String errorTitle = context.l10n.couldNotOpenDataFolder;
    final String fallbackErrorDetails = context.l10n.couldNotOpenFolderPath(
      dataPath,
    );
    final Future<OpenResult> Function(String path) openPath =
        debugOpenEmbeddedDataPath ?? OpenFilex.open;
    Object lastError;

    try {
      final Directory dir = Directory(dataPath);
      if (!dir.existsSync()) {
        await dir.create(recursive: true);
      }
      final OpenResult result = await openPath(dir.path);
      if (result.type == ResultType.done) {
        return;
      }
      lastError = result.message.trim().isNotEmpty
          ? result.message.trim()
          : fallbackErrorDetails;
    } on Object catch (error) {
      lastError = error;
    }

    final Directory parent = Directory(dataPath).parent;
    if (parent.path != dataPath && parent.existsSync()) {
      try {
        final OpenResult fallbackResult = await openPath(parent.path);
        if (fallbackResult.type == ResultType.done) {
          return;
        }
        if (fallbackResult.message.trim().isNotEmpty) {
          lastError = fallbackResult.message.trim();
        }
      } on Object catch (fallbackError) {
        lastError = fallbackError;
      }
    }

    await NotificationUtils.sendNotificationError(lastError, errorTitle);
  }

  Future<void> _showEmbeddedChainConfigDialog(
    BuildContext context,
    NodeManagementBloc bloc,
    NodeManagementState nodeState,
    String dataPath,
  ) async {
    await showSyriusBlurredDialog<void>(
      context: context,
      builder: (_) => _EmbeddedChainConfigDialog(
        bloc: bloc,
        chainId: nodeState.clientChainId,
        dataPath: dataPath,
        initialConfig: nodeState.embeddedChainConfig,
      ),
    );
  }

  Future<void> _confirmWipeAndResync(
    BuildContext context,
    NodeManagementBloc bloc,
    NodeManagementState nodeState,
    String dataPath,
  ) async {
    final int chainId = nodeState.clientChainId;
    final String? customChainOneDataPath = chainId == kChainIdDefaultValue
        ? nodeState.embeddedExternalConfig.customDataPath
        : null;
    if (customChainOneDataPath != null && customChainOneDataPath.isNotEmpty) {
      return;
    }
    final bool isOnEmbeddedNode = nodeState.confirmedNode == kEmbeddedNode;
    final bool canStartEmbedded = nodeState.embeddedNodeConfigError == null;
    final bool willResyncImmediately = isOnEmbeddedNode && canStartEmbedded;

    final String dialogTitle = willResyncImmediately
        ? context.l10n.wipeChainDataAndResyncTitle(chainId)
        : context.l10n.wipeChainSyncData(chainId);
    final String confirmButtonText = willResyncImmediately
        ? context.l10n.wipeAndResync
        : context.l10n.wipeData;
    String description = willResyncImmediately
        ? context.l10n.wipeChainDataConfirmation(chainId, dataPath)
        : !isOnEmbeddedNode
        ? context.l10n.deleteLocalSyncDatabasesKeepRemote(chainId, dataPath)
        : context.l10n.stopAndDeleteSyncDatabasesUntilGenesis(
            chainId,
            dataPath,
          );
    if (chainId == kChainIdDefaultValue) {
      final String sharedDirNotice =
          context.l10n.chainOneSharesDefaultZnndDataDirectory;
      description = '$description\n\n$sharedDirNotice';
    }

    final bool confirmed = await showWarningDialog(
      context: context,
      title: dialogTitle,
      buttonText: confirmButtonText,
      description: description,
    );
    if (!confirmed || !context.mounted) {
      return;
    }
    final EmbeddedNodeChainStatus? liveStatus = bloc
        .inspectLiveEmbeddedChainStatus(chainId: chainId);
    if (liveStatus != null) {
      bloc.add(const NodeManagementEmbeddedStatusRefreshed());
    }
    final NodeManagementState latestState = bloc.state;
    final EmbeddedNodeExternalConfigInfo latestExternalConfig =
        liveStatus?.externalConfig ?? latestState.embeddedExternalConfig;
    final EmbeddedNodeChainConfig latestChainConfig =
        liveStatus?.config ?? latestState.embeddedChainConfig;
    final bool hasCustomChainOneDataPath =
        chainId == kChainIdDefaultValue &&
        latestExternalConfig.customDataPath != null &&
        latestExternalConfig.customDataPath!.isNotEmpty;
    final bool liveReadyToLaunch = liveStatus?.isReadyToLaunch ?? true;
    if (!hasCustomChainOneDataPath &&
        willResyncImmediately &&
        liveReadyToLaunch &&
        latestExternalConfig.requiresConfirmationBeforeRewrite &&
        _willTargetChainRewriteConfig(
          latestState,
          chainId,
          configOverride: latestChainConfig,
          externalConfigOverride: latestExternalConfig,
        )) {
      final bool approved = await _confirmApproveExternalConfig(
        context,
        bloc,
        latestExternalConfig,
      );
      if (!approved || !context.mounted) {
        return;
      }
    }
    bloc.add(
      NodeManagementWipeEmbeddedNodeRequested(
        chainId: chainId,
        restartAfterWipe: willResyncImmediately,
        successTitle: context.l10n.chainDataWipedAndResyncing(chainId),
        successDetails: context.l10n.chainDataWipedDetails(chainId),
        wipedOnlySuccessTitle: context.l10n.chainSyncDataWiped(chainId),
        wipedOnlySuccessDetails: context.l10n.chainDataWipedDetails(chainId),
        connectionUnavailableMessage: context.l10n
            .connectionCouldNotBeEstablished(kEmbeddedNode),
        errorTitle: context.l10n.errorWipingChainData,
      ),
    );
  }

  Future<void> _confirmRestartEmbeddedNode(
    BuildContext context,
    NodeManagementBloc bloc,
    NodeManagementState nodeState,
  ) async {
    final int chainId = nodeState.clientChainId;
    final bool isOnEmbeddedNode = nodeState.confirmedNode == kEmbeddedNode;
    final String description = isOnEmbeddedNode
        ? context.l10n.stopAndRestartEmbeddedNodeForChain(chainId)
        : context.l10n.restartEmbeddedNodeSwitchFromNode(
            chainId,
            nodeState.confirmedNode,
          );
    final bool confirmed = await showWarningDialog(
      context: context,
      title: context.l10n.restartEmbeddedNode,
      buttonText: context.l10n.restartNode,
      description: description,
    );
    if (!confirmed || !context.mounted) {
      return;
    }
    if (nodeState.embeddedExternalConfig.requiresConfirmationBeforeRewrite &&
        _willTargetChainRewriteConfig(nodeState, chainId)) {
      final bool approved = await _confirmApproveExternalConfig(
        context,
        bloc,
        nodeState.embeddedExternalConfig,
      );
      if (!approved || !context.mounted) {
        return;
      }
    }
    bloc.add(
      NodeManagementRestartEmbeddedNodeRequested(
        successTitle: context.l10n.embeddedNodeRestarted,
        successDetails: context.l10n.embeddedNodeRestartedForChain(chainId),
        connectionUnavailableMessage: context.l10n
            .connectionCouldNotBeEstablished(kEmbeddedNode),
        errorTitle: context.l10n.errorRestartingEmbeddedNode,
      ),
    );
  }
}

class _AddNodeDialog extends StatefulWidget {
  const _AddNodeDialog({required this.bloc});

  final NodeManagementBloc bloc;

  @override
  State<_AddNodeDialog> createState() => _AddNodeDialogState();
}

class _AddNodeDialogState extends State<_AddNodeDialog> {
  final TextEditingController _nodeCtrl = TextEditingController();

  @override
  void dispose() {
    _nodeCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final String? err = InputValidators.node(
      _nodeCtrl.text,
      l10n: context.l10n,
    );
    final bool valid = _nodeCtrl.text.isNotEmpty && err == null;
    return SyriusModalShell(
      title: context.l10n.addNode,
      actions: <Widget>[
        SyriusPillButton(
          label: context.l10n.cancel,
          onPressed: () => Navigator.of(context).pop(),
        ),
        SyriusGradientButton(
          label: context.l10n.addNode,
          height: 36,
          onPressed: valid
              ? () {
                  final String node = _nodeCtrl.text.trim();
                  widget.bloc.add(
                    NodeManagementAddNodeRequested(
                      node: node,
                      duplicateDetails: context.l10n.nodeAlreadyExistsNamed(
                        node,
                      ),
                      duplicateTitle: context.l10n.nodeAlreadyExists,
                      successTitle: context.l10n.successfullyAddedNode(node),
                      successDetails: context.l10n.successfullyAddedNode(node),
                      errorTitle: context.l10n.errorAddingNewNode,
                    ),
                  );
                  Navigator.of(context).pop();
                }
              : null,
        ),
      ],
      child: TextField(
        controller: _nodeCtrl,
        autofocus: true,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(
          hintText: context.l10n.nodeAddressWithPort,
          errorText: _nodeCtrl.text.isEmpty ? null : err,
        ),
      ),
    );
  }
}

class _EditNodeDialog extends StatefulWidget {
  const _EditNodeDialog({required this.oldNode, required this.bloc});

  final String oldNode;
  final NodeManagementBloc bloc;

  @override
  State<_EditNodeDialog> createState() => _EditNodeDialogState();
}

class _EditNodeDialogState extends State<_EditNodeDialog> {
  late final TextEditingController _nodeCtrl;

  @override
  void initState() {
    super.initState();
    _nodeCtrl = TextEditingController(text: widget.oldNode);
  }

  @override
  void dispose() {
    _nodeCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final String next = _nodeCtrl.text.trim();
    if (next == widget.oldNode) {
      Navigator.of(context).pop();
      return;
    }
    widget.bloc.add(
      NodeManagementEditNodeRequested(
        oldNode: widget.oldNode,
        newNode: next,
        emptyErrorMessage: context.l10n.nodeAddressCannotBeEmpty,
        tooLongErrorMessage: context.l10n.nodeHasTooManyCharacters(
          kAddressLabelMaxLength,
        ),
        duplicateErrorMessage: context.l10n.nodeAlreadyExistsNamed(next),
        errorTitle: context.l10n.invalidNode,
      ),
    );
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final String trimmed = _nodeCtrl.text.trim();
    final String? formatErr = InputValidators.node(trimmed, l10n: context.l10n);
    final bool duplicate =
        trimmed != widget.oldNode && widget.bloc.state.nodes.contains(trimmed);
    final String? err = trimmed.isEmpty
        ? context.l10n.nodeAddressCannotBeEmpty
        : formatErr ??
              (duplicate ? context.l10n.nodeAlreadyExistsNamed(trimmed) : null);
    final bool canSave = err == null && trimmed.isNotEmpty;

    return SyriusModalShell(
      title: context.l10n.editNode,
      actions: <Widget>[
        SyriusPillButton(
          label: context.l10n.cancel,
          onPressed: () => Navigator.of(context).pop(),
        ),
        SyriusGradientButton(
          label: context.l10n.confirm,
          height: 36,
          onPressed: canSave ? _submit : null,
        ),
      ],
      child: TextField(
        controller: _nodeCtrl,
        autofocus: true,
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) {
          if (canSave) {
            _submit();
          }
        },
        decoration: InputDecoration(
          hintText: context.l10n.nodeAddressWithPort,
          errorText: err,
        ),
      ),
    );
  }
}

String _formatExternalConfigDetails(
  BuildContext context,
  EmbeddedNodeExternalConfigInfo info,
) {
  final List<String> parts = <String>[
    if (info.hasProducerSection) context.l10n.producerSection,
    if (info.customDataPath != null && info.customDataPath!.isNotEmpty)
      context.l10n.customDataPathWithValue(info.customDataPath!),
    if (info.customWalletPath != null && info.customWalletPath!.isNotEmpty)
      context.l10n.customWalletPathWithValue(info.customWalletPath!),
  ];
  return parts.join(', ');
}

Future<bool> _confirmApproveExternalConfig(
  BuildContext context,
  NodeManagementBloc bloc,
  EmbeddedNodeExternalConfigInfo info,
) async {
  final String details = _formatExternalConfigDetails(context, info);
  final bool approved = await showWarningDialog(
    context: context,
    title: context.l10n.updateSharedZnndConfig,
    buttonText: context.l10n.approveAndContinue,
    description: context.l10n.confirmUpdateSharedConfig(details),
  );
  if (!approved || !context.mounted || bloc.isClosed) {
    return false;
  }
  final Completer<bool> completer = Completer<bool>();
  bloc.add(
    NodeManagementApproveExternalConfigRequested(
      expectedFingerprint: info.fingerprint,
      completer: completer,
    ),
  );
  return await completer.future;
}

class _EmbeddedChainConfigDialog extends StatefulWidget {
  const _EmbeddedChainConfigDialog({
    required this.bloc,
    required this.chainId,
    required this.dataPath,
    required this.initialConfig,
  });

  final NodeManagementBloc bloc;
  final int chainId;
  final String dataPath;
  final EmbeddedNodeChainConfig initialConfig;

  @override
  State<_EmbeddedChainConfigDialog> createState() =>
      _EmbeddedChainConfigDialogState();
}

class _EmbeddedChainConfigDialogState
    extends State<_EmbeddedChainConfigDialog> {
  late final TextEditingController _genesisCtrl;
  late final TextEditingController _seedersCtrl;

  @override
  void initState() {
    super.initState();
    _genesisCtrl = TextEditingController(
      text: widget.initialConfig.genesisFilePath ?? '',
    );
    _seedersCtrl = TextEditingController(
      text: widget.initialConfig.seeders.join('\n'),
    );
  }

  @override
  void dispose() {
    _genesisCtrl.dispose();
    _seedersCtrl.dispose();
    super.dispose();
  }

  Future<void> _browseGenesisFile() async {
    try {
      final XFile? file = await openFile(
        acceptedTypeGroups: const <XTypeGroup>[
          XTypeGroup(label: 'JSON', extensions: <String>['json']),
        ],
        initialDirectory: Directory(widget.dataPath).existsSync()
            ? widget.dataPath
            : null,
      );
      if (file != null && file.path.isNotEmpty && mounted) {
        setState(() {
          _genesisCtrl.text = file.path;
        });
      }
    } on Object catch (_) {}
  }

  String? _validateGenesis(BuildContext context) {
    final String trimmed = _genesisCtrl.text.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    try {
      EmbeddedNodeStorage.validateGenesisFile(
        trimmed,
        expectedChainId: widget.chainId,
        chainDataPath: widget.dataPath,
      );
      return null;
    } on LocalizedSyriusException catch (error) {
      return error.localizedMessage(context.l10n);
    } on Object catch (error) {
      return error.toString();
    }
  }

  String? _validateSeeders(BuildContext context) {
    final List<String> lines = _seedersCtrl.text.split(RegExp(r'\r?\n'));
    try {
      EmbeddedNodeStorage.parseAndValidateSeeders(lines);
      return null;
    } on LocalizedSyriusException catch (error) {
      return error.localizedMessage(context.l10n);
    } on Object catch (error) {
      return error.toString();
    }
  }

  Future<void> _submit(BuildContext context) async {
    final String trimmedGenesis = _genesisCtrl.text.trim();
    final List<String> parsedSeeders =
        EmbeddedNodeStorage.parseAndValidateSeeders(
          _seedersCtrl.text.split(RegExp(r'\r?\n')),
        );
    final EmbeddedNodeChainConfig nextConfig = EmbeddedNodeChainConfig(
      genesisFilePath: trimmedGenesis.isEmpty ? null : trimmedGenesis,
      seeders: parsedSeeders,
    );
    final EmbeddedNodeExternalConfigInfo externalConfig =
        widget.bloc.state.embeddedExternalConfig;
    final bool willRewriteConfig =
        widget.chainId != kChainIdDefaultValue ||
        !nextConfig.isEmpty ||
        externalConfig.isSyriusManaged;
    if (externalConfig.requiresConfirmationBeforeRewrite && willRewriteConfig) {
      final bool approved = await _confirmApproveExternalConfig(
        context,
        widget.bloc,
        externalConfig,
      );
      if (!approved || !context.mounted) {
        return;
      }
    }
    widget.bloc.add(
      NodeManagementEmbeddedChainConfigSaved(
        chainId: widget.chainId,
        config: nextConfig,
        successTitle: context.l10n.chainConfigSaved(widget.chainId),
        successDetails: context.l10n.chainConfigSavedDetails(widget.chainId),
        connectionUnavailableMessage: context.l10n
            .connectionCouldNotBeEstablished(kEmbeddedNode),
        errorTitle: context.l10n.errorSavingChainConfiguration,
      ),
    );
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final String defaultGenesisPath = p.join(widget.dataPath, 'genesis.json');
    final String? genesisError = _validateGenesis(context);
    final String? seedersError = _validateSeeders(context);
    final bool canSave = genesisError == null && seedersError == null;

    return SyriusModalShell(
      title: context.l10n.configureChainNumber(widget.chainId),
      actions: <Widget>[
        SyriusPillButton(
          label: context.l10n.cancel,
          onPressed: () => Navigator.of(context).pop(),
        ),
        SyriusGradientButton(
          key: const Key('embedded_chain_config_save_button'),
          label: context.l10n.save,
          height: 36,
          onPressed: canSave ? () => unawaited(_submit(context)) : null,
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            context.l10n.customGenesisAndSeedersHint(defaultGenesisPath),
            style: TextStyle(
              fontSize: 12.5,
              height: 1.4,
              color: tokens.textSecondary,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            context.l10n.genesisFilePath.toUpperCase(),
            style: tokens.microLabelStyle(),
          ),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: TextField(
                  key: const Key('embedded_chain_genesis_input'),
                  controller: _genesisCtrl,
                  style: tokens.monoStyle(fontSize: 12.5),
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: defaultGenesisPath,
                    errorText: genesisError,
                    errorMaxLines: 3,
                    suffixIcon: _genesisCtrl.text.isNotEmpty
                        ? IconButton(
                            tooltip: context.l10n.clear,
                            icon: const Icon(Icons.close, size: 16),
                            onPressed: () => setState(_genesisCtrl.clear),
                          )
                        : null,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SyriusPillButton(
                label: context.l10n.browse,
                compact: true,
                height: 40,
                onPressed: () => unawaited(_browseGenesisFile()),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            context.l10n.p2pSeedersOptional.toUpperCase(),
            style: tokens.microLabelStyle(),
          ),
          const SizedBox(height: 6),
          TextField(
            key: const Key('embedded_chain_seeders_input'),
            controller: _seedersCtrl,
            minLines: 3,
            maxLines: 5,
            style: tokens.monoStyle(fontSize: 12),
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: 'enode://<128-hex-id>@<ip>:<port>',
              errorText: seedersError,
              errorMaxLines: 3,
            ),
          ),
        ],
      ),
    );
  }
}

class _ActivateSporkDialog extends StatefulWidget {
  const _ActivateSporkDialog({required this.spork});

  final Spork spork;

  @override
  State<_ActivateSporkDialog> createState() => _ActivateSporkDialogState();
}

class _ActivateSporkDialogState extends State<_ActivateSporkDialog> {
  final TextEditingController _confirmCtrl = TextEditingController();

  @override
  void dispose() {
    _confirmCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool matches = _confirmCtrl.text.trim() == widget.spork.name;
    return SyriusModalShell(
      title: context.l10n.activateSpork,
      leadingIcon: Icons.warning_amber_rounded,
      leadingIconColor: tokens.warning,
      actions: <Widget>[
        SyriusPillButton(
          label: context.l10n.cancel,
          onPressed: () => Navigator.of(context).pop(false),
        ),
        SyriusGradientButton(
          label: context.l10n.activate,
          height: 36,
          onPressed: matches ? () => Navigator.of(context).pop(true) : null,
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            context.l10n.typeSporkNameToConfirm(widget.spork.name),
            style: TextStyle(
              fontSize: 13,
              color: tokens.textSecondary,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _confirmCtrl,
            autofocus: true,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(hintText: widget.spork.name),
          ),
        ],
      ),
    );
  }
}
