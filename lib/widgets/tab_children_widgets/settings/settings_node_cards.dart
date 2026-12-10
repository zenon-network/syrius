part of '../settings_tab_child.dart';

extension _NodeSettingsPaneCards on _NodeSettingsPaneState {
  Widget _buildEmbeddedNodeCard(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required NodeManagementBloc bloc,
    required NodeManagementState nodeState,
    required bool isUsingEmbeddedNode,
    required ReleaseUpdateService? releaseUpdates,
  }) {
    final bool supportsEmbedded = platformCapabilities.supportsEmbeddedNode;
    final bool isCustomChain = nodeState.clientChainId != kChainIdDefaultValue;
    final bool isBusy = nodeState.isNodeOperationInProgress;
    final String? standaloneCustomDataPath = !isCustomChain
        ? nodeState.embeddedExternalConfig.customDataPath
        : null;
    final bool isChainOneCustomDataPath =
        standaloneCustomDataPath != null && standaloneCustomDataPath.isNotEmpty;
    final String dataPath = nodeState.embeddedNodeDataPath.isNotEmpty
        ? nodeState.embeddedNodeDataPath
        : EmbeddedNodeStorage.dataPathForChainId(nodeState.clientChainId);
    final String? effectiveGenesisPath = nodeState.effectiveEmbeddedGenesisPath;
    final LocalizedSyriusException? configError =
        nodeState.embeddedNodeConfigError;

    return BlocBuilder<AboutBloc, AboutState>(
      builder: (_, AboutState aboutState) {
        final String? detectedVer =
            isUsingEmbeddedNode && aboutState is AboutPopulated
            ? aboutState.nodeInfo.processInfo?.version
            : null;
        if (detectedVer != null &&
            releaseUpdates != null &&
            releaseUpdates.currentEmbeddedNodeVersion != detectedVer) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            releaseUpdates.setCurrentEmbeddedNodeVersion(detectedVer);
          });
        }
        final String nodeVer = detectedVer ?? '—';
        final ReleaseInfo? nodeRel = releaseUpdates?.embeddedNodeRelease;
        final bool hasNodeUpdate =
            (releaseUpdates?.hasEmbeddedNodeUpdate ?? false) && nodeRel != null;
        final bool isChecking = releaseUpdates?.isChecking ?? false;
        final DateTime? lastCheckedAt = releaseUpdates?.lastCheckedAt;
        final DateFormat releaseDateFormat =
            _NodeSettingsPaneState._releaseDateFormat;
        final String newestText = nodeRel != null
            ? nodeRel.publishedAt != null
                  ? '${nodeRel.tagName}  '
                        '${releaseDateFormat.format(nodeRel.publishedAt!)}'
                  : nodeRel.tagName
            : '—';
        final String checkedText = lastCheckedAt != null
            ? _NodeSettingsPaneState._checkedTimeFormat.format(lastCheckedAt)
            : '—';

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
                      context.l10n.embeddedNode,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        color: tokens.textPrimary,
                      ),
                    ),
                    const Spacer(),
                    if (hasNodeUpdate)
                      SyriusStatusBadge(
                        label: context.l10n.versionIsOut(nodeRel.tagName),
                        tone: SyriusBadgeTone.release,
                      )
                    else if (releaseUpdates != null)
                      SyriusGhostButton(
                        label: context.l10n.refresh,
                        icon: Icons.refresh_rounded,
                        onPressed: isChecking
                            ? null
                            : () => unawaited(
                                releaseUpdates.checkNow(force: true),
                              ),
                      ),
                  ],
                ),
              ),
              Divider(height: 1, color: tokens.border),
              Padding(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Expanded(
                          child: Column(
                            children: <Widget>[
                              SyriusKeyValueRow(
                                label: context.l10n.running,
                                labelWidth: 84,
                                value: Text(
                                  nodeVer,
                                  style: tokens.monoStyle(
                                    fontSize: 12.5,
                                    color: tokens.textPrimary,
                                  ),
                                ),
                              ),
                              SyriusKeyValueRow(
                                label: context.l10n.chain,
                                labelWidth: 84,
                                value: Text(
                                  '${nodeState.clientChainId}',
                                  key: const Key('embedded_node_chain_id'),
                                  style: tokens.monoStyle(
                                    fontSize: 12.5,
                                    color: tokens.textPrimary,
                                  ),
                                ),
                              ),
                              SyriusKeyValueRow(
                                label: context.l10n.data,
                                labelWidth: 84,
                                value: InkWell(
                                  key: const Key('embedded_node_data_path'),
                                  onTap: () => unawaited(
                                    _openEmbeddedDataPath(context, dataPath),
                                  ),
                                  child: Row(
                                    children: <Widget>[
                                      Flexible(
                                        child: Text(
                                          dataPath,
                                          overflow: TextOverflow.ellipsis,
                                          style: tokens.monoStyle(
                                            fontSize: 12,
                                            color: tokens.textSecondary,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Icon(
                                        Icons.open_in_new,
                                        size: 13,
                                        color: tokens.textMuted,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 20),
                        Expanded(
                          child: Column(
                            children: <Widget>[
                              SyriusKeyValueRow(
                                label: context.l10n.newest,
                                labelWidth: 84,
                                value: Text(
                                  newestText,
                                  overflow: TextOverflow.ellipsis,
                                  style: tokens.monoStyle(
                                    fontSize: 12.5,
                                    color: hasNodeUpdate
                                        ? tokens.textPrimary
                                        : tokens.textSecondary,
                                  ),
                                ),
                              ),
                              SyriusKeyValueRow(
                                label: context.l10n.checked,
                                labelWidth: 84,
                                value: Text(
                                  checkedText,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: tokens.textSecondary,
                                  ),
                                ),
                              ),
                              if (supportsEmbedded && isCustomChain)
                                SyriusKeyValueRow(
                                  label: context.l10n.seeders,
                                  labelWidth: 84,
                                  value: Text(
                                    context.l10n.seedersCount(
                                      nodeState
                                          .embeddedChainConfig
                                          .seeders
                                          .length,
                                    ),
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: tokens.textSecondary,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (supportsEmbedded && isCustomChain) ...<Widget>[
                      SyriusKeyValueRow(
                        label: context.l10n.genesis,
                        labelWidth: 84,
                        value: Row(
                          children: <Widget>[
                            Flexible(
                              child: Text(
                                effectiveGenesisPath ??
                                    context.l10n.notConfigured,
                                key: const Key('embedded_node_genesis_status'),
                                overflow: TextOverflow.ellipsis,
                                style: effectiveGenesisPath != null
                                    ? tokens.monoStyle(
                                        fontSize: 12,
                                        color: configError != null
                                            ? tokens.warning
                                            : tokens.textSecondary,
                                      )
                                    : TextStyle(
                                        fontSize: 12.5,
                                        color: tokens.warning,
                                      ),
                              ),
                            ),
                            if (effectiveGenesisPath != null &&
                                nodeState
                                    .isEmbeddedGenesisAutoDetected) ...<Widget>[
                              const SizedBox(width: 8),
                              SyriusStatusBadge(
                                label: context.l10n.autoDetected,
                                tone: SyriusBadgeTone.info,
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (configError != null) ...<Widget>[
                        const SizedBox(height: 10),
                        Container(
                          key: const Key('embedded_node_genesis_warning'),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: tokens.warningSurface,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: tokens.warningBorder),
                          ),
                          child: Row(
                            children: <Widget>[
                              Icon(
                                Icons.warning_amber_rounded,
                                size: 15,
                                color: tokens.warning,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  configError.localizedMessage(context.l10n),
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
                    if (supportsEmbedded &&
                        nodeState
                            .embeddedExternalConfig
                            .hasStandaloneConfig) ...<Widget>[
                      const SizedBox(height: 10),
                      _buildExternalConfigBanner(
                        context,
                        tokens,
                        bloc: bloc,
                        info: nodeState.embeddedExternalConfig,
                        isBusy: isBusy,
                        isChainOneCustomDataPath: isChainOneCustomDataPath,
                      ),
                    ],
                    if (nodeState.isWipingEmbeddedNode ||
                        nodeState.isRestartingEmbeddedNode) ...<Widget>[
                      const SizedBox(height: 12),
                      Row(
                        children: <Widget>[
                          SizedBox.square(
                            dimension: 13,
                            child: CircularProgressIndicator(
                              strokeWidth: 1.8,
                              valueColor: AlwaysStoppedAnimation<Color>(
                                tokens.znnInk,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              nodeState.isWipingEmbeddedNode
                                  ? (nodeState.confirmedNode == kEmbeddedNode &&
                                            nodeState.embeddedNodeConfigError ==
                                                null
                                        ? context.l10n
                                              .wipingChainDataAndResyncing(
                                                nodeState.clientChainId,
                                              )
                                        : context.l10n.wipingChainSyncData(
                                            nodeState.clientChainId,
                                          ))
                                  : context.l10n.restartingEmbeddedNodeForChain(
                                      nodeState.clientChainId,
                                    ),
                              style: TextStyle(
                                fontSize: 12.5,
                                color: tokens.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                    if (hasNodeUpdate) ...<Widget>[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: tokens.surfaceElevated,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: tokens.border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Row(
                              children: <Widget>[
                                Icon(
                                  Icons.system_update_alt_rounded,
                                  size: 15,
                                  color: tokens.znnInk,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    context.l10n.versionIsOut(nodeRel.tagName),
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w500,
                                      color: tokens.textPrimary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: <Widget>[
                                SyriusGradientButton(
                                  label: context.l10n.openReleasePage,
                                  height: 32,
                                  fontSize: 12.5,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                  ),
                                  onPressed: () => unawaited(
                                    NavigationUtils.openUrl(nodeRel.htmlUrl),
                                  ),
                                ),
                                SyriusGhostButton(
                                  label: context.l10n.useBundledNode,
                                  onPressed: isBusy
                                      ? null
                                      : () => _connectNode(
                                          context,
                                          bloc,
                                          kEmbeddedNode,
                                        ),
                                ),
                                SyriusGhostButton(
                                  label: context.l10n.openDataFolder,
                                  onPressed: () => unawaited(
                                    _openEmbeddedDataPath(context, dataPath),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (supportsEmbedded) ...<Widget>[
                Divider(height: 1, color: tokens.border),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 12,
                  ),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: <Widget>[
                      SyriusPillButton(
                        key: const Key('embedded_node_restart_button'),
                        label: context.l10n.restartNode,
                        icon: Icons.restart_alt_rounded,
                        compact: true,
                        isLoading: nodeState.isRestartingEmbeddedNode,
                        onPressed: isBusy
                            ? null
                            : () => unawaited(
                                _confirmRestartEmbeddedNode(
                                  context,
                                  bloc,
                                  nodeState,
                                ),
                              ),
                      ),
                      Tooltip(
                        message: isChainOneCustomDataPath
                            ? context.l10n.cannotWipeCustomDataPath(
                                standaloneCustomDataPath,
                              )
                            : '',
                        child: SyriusPillButton(
                          key: const Key('embedded_node_wipe_resync_button'),
                          label: context.l10n.wipeAndResync,
                          icon: Icons.delete_sweep_outlined,
                          compact: true,
                          destructive: true,
                          isLoading: nodeState.isWipingEmbeddedNode,
                          onPressed: isBusy || isChainOneCustomDataPath
                              ? null
                              : () => unawaited(
                                  _confirmWipeAndResync(
                                    context,
                                    bloc,
                                    nodeState,
                                    dataPath,
                                  ),
                                ),
                        ),
                      ),
                      if (isCustomChain)
                        SyriusPillButton(
                          key: const Key(
                            'embedded_node_configure_chain_button',
                          ),
                          label: context.l10n.configureChain,
                          icon: Icons.tune_rounded,
                          compact: true,
                          isLoading: nodeState.isSavingEmbeddedChainConfig,
                          onPressed: isBusy
                              ? null
                              : () => unawaited(
                                  _showEmbeddedChainConfigDialog(
                                    context,
                                    bloc,
                                    nodeState,
                                    dataPath,
                                  ),
                                ),
                        ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildExternalConfigBanner(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required NodeManagementBloc bloc,
    required EmbeddedNodeExternalConfigInfo info,
    required bool isBusy,
    required bool isChainOneCustomDataPath,
  }) {
    final String details = _formatExternalConfigDetails(context, info);
    return Container(
      key: const Key('embedded_node_external_config_banner'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: info.modificationApproved
            ? tokens.surfaceElevated
            : tokens.warningSurface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: info.modificationApproved
              ? tokens.border
              : tokens.warningBorder,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                info.modificationApproved
                    ? Icons.verified_user_outlined
                    : Icons.warning_amber_rounded,
                size: 15,
                color: info.modificationApproved
                    ? tokens.znnInk
                    : tokens.warning,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  context.l10n.standaloneZnndConfigDetected,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: tokens.textPrimary,
                  ),
                ),
              ),
              if (info.modificationApproved)
                SyriusStatusBadge(
                  label: context.l10n.configUpdatesApproved,
                  tone: SyriusBadgeTone.info,
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            context.l10n.detectedSettingsList(details),
            style: TextStyle(fontSize: 12, color: tokens.textPrimary),
          ),
          const SizedBox(height: 4),
          Text(
            context.l10n.defaultChainOneLeavesConfigUntouched,
            style: TextStyle(fontSize: 11.5, color: tokens.textSecondary),
          ),
          if (isChainOneCustomDataPath &&
              info.customDataPath != null &&
              info.customDataPath!.isNotEmpty) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              context.l10n.cannotWipeCustomDataPath(info.customDataPath!),
              key: const Key('embedded_node_custom_data_path_wipe_notice'),
              style: TextStyle(fontSize: 11.5, color: tokens.warning),
            ),
          ],
          if (!info.modificationApproved) ...<Widget>[
            const SizedBox(height: 8),
            SyriusPillButton(
              key: const Key('embedded_node_approve_external_config_button'),
              label: context.l10n.approveConfigUpdates,
              compact: true,
              height: 28,
              onPressed: isBusy
                  ? null
                  : () => unawaited(
                      _confirmApproveExternalConfig(context, bloc, info),
                    ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildChainIdCard(
    BuildContext context,
    SyriusThemeTokens tokens,
    NodeManagementBloc bloc,
    NodeManagementState nodeState,
  ) {
    final bool followsNode =
        nodeState.clientChainId == nodeState.connectedNodeChainId;
    final String summary = followsNode
        ? context.l10n.followsTheNode(nodeState.clientChainId)
        : '${nodeState.clientChainId} · ${nodeState.connectedNodeChainId}';

    return _SettingsCollapsibleCard(
      title: context.l10n.chainIdentifier,
      trailingSummary: summary,
      trailingSummaryColor: followsNode ? tokens.textMuted : tokens.warning,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (!followsNode) ...<Widget>[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: tokens.warningSurface,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: tokens.warningBorder),
              ),
              child: Row(
                children: <Widget>[
                  Icon(
                    Icons.warning_amber_rounded,
                    size: 15,
                    color: tokens.warning,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      context.l10n.clientChainDiffersFromNode(
                        nodeState.clientChainId,
                        nodeState.connectedNodeChainId,
                      ),
                      style: TextStyle(fontSize: 12, color: tokens.textPrimary),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              SyriusPillButton(
                label: context.l10n.followNodeChain(
                  nodeState.connectedNodeChainId,
                ),
                compact: true,
                highlighted: followsNode,
                onPressed: nodeState.isNodeOperationInProgress || followsNode
                    ? null
                    : () => unawaited(
                        _applyChainId(
                          context,
                          bloc,
                          nodeState,
                          nodeState.connectedNodeChainId,
                        ),
                      ),
              ),
              SyriusPillButton(
                label: context.l10n.chainNumber(1),
                compact: true,
                highlighted: nodeState.clientChainId == 1,
                onPressed:
                    nodeState.isNodeOperationInProgress ||
                        nodeState.clientChainId == 1
                    ? null
                    : () =>
                          unawaited(_applyChainId(context, bloc, nodeState, 1)),
              ),
              SyriusPillButton(
                label: context.l10n.chainNumber(3),
                compact: true,
                highlighted: nodeState.clientChainId == 3,
                onPressed:
                    nodeState.isNodeOperationInProgress ||
                        nodeState.clientChainId == 3
                    ? null
                    : () =>
                          unawaited(_applyChainId(context, bloc, nodeState, 3)),
              ),
              SizedBox(
                width: 140,
                height: 32,
                child: TextField(
                  controller: _chainIdController,
                  enabled: !nodeState.isNodeOperationInProgress,
                  inputFormatters: <TextInputFormatter>[
                    FilteringTextInputFormatter.digitsOnly,
                  ],
                  style: tokens.monoStyle(fontSize: 12.5),
                  onSubmitted: (String value) {
                    final int? nextId = int.tryParse(value.trim());
                    if (nextId != null) {
                      unawaited(
                        _applyChainId(context, bloc, nodeState, nextId),
                      );
                      _chainIdController.clear();
                    }
                  },
                  decoration: InputDecoration(
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 7,
                    ),
                    hintText: context.l10n.customId,
                    hintStyle: TextStyle(fontSize: 12, color: tokens.textMuted),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPeersCard(BuildContext context, SyriusThemeTokens tokens) {
    return BlocBuilder<PeersBloc, PeersState>(
      builder: (_, PeersState peersState) {
        final List<Peer> peers = peersState is PeersPopulated
            ? peersState.peers
            : const <Peer>[];
        return _SettingsCollapsibleCard(
          title: context.l10n.peers,
          count: peers.length,
          child: peers.isEmpty
              ? Text(
                  context.l10n.noPeersFound,
                  style: TextStyle(fontSize: 13, color: tokens.textMuted),
                )
              : Column(
                  children: peers
                      .map(
                        (Peer peer) => Padding(
                          padding: const EdgeInsets.symmetric(vertical: 5),
                          child: Row(
                            children: <Widget>[
                              SizedBox(
                                width: 150,
                                child: Text(
                                  peer.ip,
                                  style: tokens.monoStyle(
                                    fontSize: 12,
                                    color: tokens.textPrimary,
                                  ),
                                ),
                              ),
                              Expanded(
                                child: Text(
                                  peer.publicKey,
                                  overflow: TextOverflow.ellipsis,
                                  style: tokens.monoStyle(
                                    fontSize: 11.5,
                                    color: tokens.textMuted,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                      .toList(),
                ),
        );
      },
    );
  }

  Widget _buildSporksCard(BuildContext context, SyriusThemeTokens tokens) {
    final List<Spork> sporks = _sporks ?? const <Spork>[];
    return _SettingsCollapsibleCard(
      title: context.l10n.sporks,
      count: _sporks?.length,
      trailingSummary: context.l10n.sporksMode,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  context.l10n.networkProtocolUpgradesOnChain,
                  style: TextStyle(fontSize: 12, color: tokens.textMuted),
                ),
              ),
              SyriusPillButton(
                label: context.l10n.refresh,
                icon: Icons.refresh_rounded,
                compact: true,
                isLoading: _loadingSporks,
                onPressed: _loadingSporks
                    ? null
                    : () => unawaited(_loadSporks()),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (_loadingSporks && _sporks == null)
            const Padding(
              padding: EdgeInsets.all(16),
              child: SyriusLoadingWidget(),
            )
          else if (_sporksError != null && _sporks == null)
            Text(
              _sporksError!,
              style: TextStyle(fontSize: 12.5, color: tokens.error),
            )
          else if (sporks.isEmpty)
            Text(
              context.l10n.noneYet,
              style: TextStyle(fontSize: 13, color: tokens.textMuted),
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                for (int index = 0; index < sporks.length; index++) ...<Widget>[
                  if (index > 0) Divider(height: 1, color: tokens.border),
                  _buildSporkRow(context, tokens, sporks[index]),
                ],
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildSporkRow(
    BuildContext context,
    SyriusThemeTokens tokens,
    Spork spork,
  ) {
    final String sporkId = spork.id.toString();
    final bool isActivating = _activatingSporkId == sporkId;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  spork.name,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: tokens.textPrimary,
                  ),
                ),
                if (spork.description.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 2),
                  Text(
                    spork.description,
                    style: TextStyle(fontSize: 12, color: tokens.textSecondary),
                  ),
                ],
                const SizedBox(height: 2),
                Text(
                  sporkId.short,
                  style: tokens.monoStyle(
                    fontSize: 11,
                    color: tokens.textMuted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          if (spork.activated)
            SyriusStatusBadge(
              label: context.l10n.activatedAtHeight(
                _NodeSettingsPaneState._intFormat.format(
                  spork.enforcementHeight,
                ),
              ),
              tone: SyriusBadgeTone.success,
            )
          else ...<Widget>[
            SyriusStatusBadge(
              label: context.l10n.pending,
              tone: SyriusBadgeTone.warning,
            ),
            const SizedBox(width: 8),
            SyriusPillButton(
              label: context.l10n.activate,
              compact: true,
              height: 28,
              isLoading: isActivating,
              onPressed: _activatingSporkId != null
                  ? null
                  : () => unawaited(_confirmAndActivateSpork(context, spork)),
            ),
          ],
        ],
      ),
    );
  }
}
