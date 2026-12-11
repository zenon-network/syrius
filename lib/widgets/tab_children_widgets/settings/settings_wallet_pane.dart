part of '../settings_tab_child.dart';

// =============================================================================
// 5. WALLET (Screen 33)
// =============================================================================

class _WalletSettingsPane extends StatefulWidget {
  const _WalletSettingsPane();

  @override
  State<_WalletSettingsPane> createState() => _WalletSettingsPaneState();
}

class _WalletSettingsPaneState extends State<_WalletSettingsPane> {
  List<WalletFileMetadata> _wallets = const <WalletFileMetadata>[];
  bool _isAddingWallet = false;

  @override
  void initState() {
    super.initState();
    unawaited(_refreshWallets());
  }

  Future<void> _refreshWallets() async {
    final List<WalletFileMetadata> found = await WalletUtils.discoverWallets();
    if (mounted) {
      setState(() => _wallets = found);
    }
  }

  Future<void> _showRenameWalletDialog(
    BuildContext context,
    WalletFileMetadata meta,
  ) async {
    final bool? renamed = await showSyriusBlurredDialog<bool>(
      context: context,
      maxWidth: 400,
      builder: (_) => _RenameWalletDialog(meta: meta),
    );
    if (renamed ?? false) {
      await _refreshWallets();
    }
  }

  Future<void> _confirmRemoveInactiveWallet(
    BuildContext context,
    WalletFileMetadata meta,
  ) async {
    const int maxPasswordAttempts = 3;
    int failedAttempts = 0;
    final NavigatorState rootNavigator = Navigator.of(
      context,
      rootNavigator: true,
    );
    final String errorTitle = context.l10n.errorRemovingWalletFile;
    String? verifiedBaseAddress = meta.baseAddress;
    final bool confirmed = await showSyriusPasswordConfirmDialog(
      context: context,
      title: context.l10n.removeName(meta.displayName),
      description: context.l10n.deletesEncryptedWalletFileFromComputer,
      confirmLabel: context.l10n.removeWallet,
      passwordHint: context.l10n.password,
      wrongPasswordText: context.l10n.incorrectPassword,
      verifyPassword: (String password) async {
        if (failedAttempts >= maxPasswordAttempts) {
          return false;
        }
        WalletFile? decrypted;
        try {
          decrypted = await WalletUtils.decryptWalletFile(
            meta.walletPath,
            password,
          );
          if ((verifiedBaseAddress == null || verifiedBaseAddress!.isEmpty) &&
              !decrypted.isHardwareWallet) {
            try {
              verifiedBaseAddress = await decrypted.access<String>(
                (Wallet wallet) async =>
                    (await (await wallet.getAccount()).getAddress()).toString(),
              );
            } on Object catch (_) {}
          }
          return true;
        } on Object catch (_) {
          // Cap wrong guesses per modal open without triggering auto-erase
          // (auto-erasing here would let an attacker delete a wallet by
          // submitting wrong guesses).
          failedAttempts++;
          if (failedAttempts >= maxPasswordAttempts &&
              mounted &&
              rootNavigator.canPop()) {
            rootNavigator.pop(false);
          }
          return false;
        } finally {
          if (decrypted != null) {
            try {
              await decrypted.close();
            } on Object catch (_) {}
          }
        }
      },
    );
    if (!confirmed) {
      return;
    }
    try {
      final String? baseAddress =
          verifiedBaseAddress ??
          (await WalletFile.peekMetadata(meta.walletPath))?.baseAddress;
      final File file = File(meta.walletPath);
      if (file.existsSync()) {
        await file.delete();
      }
      await WalletUtils.cleanupRemovedWalletData(
        meta.walletPath,
        baseAddress: baseAddress,
      );
      await _refreshWallets();
    } on Object catch (e) {
      await NotificationUtils.sendNotificationError(e, errorTitle);
    }
  }

  Future<void> _onAddWalletPressed(BuildContext context) async {
    if (_isAddingWallet) {
      return;
    }
    final NavigatorState nav = Navigator.of(context, rootNavigator: true);
    setState(() => _isAddingWallet = true);
    try {
      await InitUtils.teardownWalletSession();
      if (!mounted) {
        return;
      }
      // Replace the active unlocked shell with a locked MainAppContainer
      // (kWalletInitCompleted is now false) beneath AccessWalletScreen so
      // navigating back from onboarding lands on the lock screen cleanly.
      nav
        ..pushNamedAndRemoveUntil(MainAppContainer.route, (_) => false)
        ..pushNamed(AccessWalletScreen.route);
    } finally {
      if (mounted) {
        setState(() => _isAddingWallet = false);
      }
    }
  }

  Future<void> _confirmDeleteCache(BuildContext context) async {
    final bool? confirmed = await showSyriusConfirmDialog(
      context: context,
      title: context.l10n.deleteCache,
      description:
          '${context.l10n.nodeDataAndNotificationsLabelsStay}\n\n'
          '${context.l10n.deleteWalletCacheAndCloseApp}',
      confirmLabel: context.l10n.delete,
      destructive: true,
      leadingIcon: Icons.warning_amber_rounded,
    );
    if (confirmed == true && context.mounted) {
      NavigationUtils.pushReplacement(
        context,
        const SplashScreen(deleteCacheFlow: true),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final AppUiPreferencesNotifier uiPrefs = context
        .watch<AppUiPreferencesNotifier>();

    return BlocBuilder<SettingsWalletOptionsBloc, SettingsWalletOptionsState>(
      builder: (BuildContext context, SettingsWalletOptionsState state) {
        final SettingsWalletOptionsBloc bloc = context
            .read<SettingsWalletOptionsBloc>();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SyriusCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: <Widget>[
                  _SettingsRow(
                    title: context.l10n.autoReceive,
                    subtitle: context.l10n.offReceiveEachTransactionByHand,
                    trailing: Switch(
                      value: state.autoReceive,
                      onChanged: (bool enabled) {
                        final String status = enabled
                            ? context.l10n.enabled
                            : context.l10n.disabled;
                        bloc.add(
                          SettingsWalletOptionsAutoReceiveToggled(
                            enabled: enabled,
                            notificationTitle: context.l10n.autoReceiverStatus(
                              status,
                            ),
                            notificationDetails: context.l10n
                                .autoReceiverPreferenceStatus(status),
                            errorTitle:
                                context.l10n.errorSettingAutoReceivePreference,
                          ),
                        );
                      },
                    ),
                  ),
                  Divider(height: 1, color: tokens.border),
                  _SettingsRow(
                    title: context.l10n.desktopNotifications,
                    subtitle: context.l10n.incomingFundsAndZapsInTray,
                    trailing: Switch(
                      value: state.enableDesktopNotifications,
                      onChanged: (bool enabled) {
                        final String status = enabled
                            ? context.l10n.enabled
                            : context.l10n.disabled;
                        bloc.add(
                          SettingsWalletOptionsDesktopNotificationsToggled(
                            enabled: enabled,
                            notificationTitle: context.l10n
                                .desktopNotificationsStatus(status),
                            notificationDetails: context.l10n
                                .desktopNotificationsPreferenceStatus(status),
                            errorTitle:
                                context.l10n.errorSettingDesktopNotifications,
                          ),
                        );
                      },
                    ),
                  ),
                  if (platformCapabilities.supportsLaunchAtStartup) ...<Widget>[
                    Divider(height: 1, color: tokens.border),
                    _SettingsRow(
                      title: context.l10n.launchAtStartup,
                      trailing: Switch(
                        value: state.launchAtStartup,
                        onChanged: (bool enabled) {
                          final String status = enabled
                              ? context.l10n.enabled
                              : context.l10n.disabled;
                          bloc.add(
                            SettingsWalletOptionsLaunchAtStartupToggled(
                              enabled: enabled,
                              notificationTitle: context.l10n
                                  .launchAtStartupStatus(status),
                              notificationDetails: context.l10n
                                  .launchAtStartupPreferenceStatus(status),
                              errorTitle:
                                  context.l10n.errorSettingLaunchAtStartup,
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                  Divider(height: 1, color: tokens.border),
                  _buildModesRow(context, tokens, uiPrefs),
                  Divider(height: 1, color: tokens.border),
                  _SettingsRow(
                    title: context.l10n.deleteCache,
                    subtitle: context.l10n.nodeDataAndNotificationsLabelsStay,
                    trailing: SyriusPillButton(
                      label: context.l10n.delete,
                      compact: true,
                      onPressed: () => unawaited(_confirmDeleteCache(context)),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            _SettingsCollapsibleCard(
              title: context.l10n.walletsOnThisComputer,
              count: _wallets.length,
              trailingSummary: context.l10n.renameRemoveAdd,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  if (_wallets.isEmpty)
                    Text(
                      context.l10n.noneYet,
                      style: TextStyle(fontSize: 13, color: tokens.textMuted),
                    )
                  else
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        for (
                          int index = 0;
                          index < _wallets.length;
                          index++
                        ) ...<Widget>[
                          if (index > 0)
                            Divider(height: 1, color: tokens.border),
                          _buildWalletRow(context, tokens, _wallets[index]),
                        ],
                      ],
                    ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: SyriusPillButton(
                      label: context.l10n.addAWallet,
                      icon: Icons.add,
                      compact: true,
                      isLoading: _isAddingWallet,
                      onPressed: _isAddingWallet
                          ? null
                          : () => unawaited(_onAddWalletPressed(context)),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildWalletRow(
    BuildContext context,
    SyriusThemeTokens tokens,
    WalletFileMetadata meta,
  ) {
    final bool isActive =
        kWalletPath != null && p.equals(meta.walletPath, kWalletPath!);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: <Widget>[
          Icon(
            meta.isHardwareWallet ? Icons.usb_rounded : Icons.vpn_key_outlined,
            size: 16,
            color: isActive ? tokens.znnGreen : tokens.textMuted,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Flexible(
                      child: Text(
                        meta.displayName,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                          color: tokens.textPrimary,
                        ),
                      ),
                    ),
                    if (isActive) ...<Widget>[
                      const SizedBox(width: 8),
                      SyriusStatusBadge(
                        label: context.l10n.active,
                        tone: SyriusBadgeTone.success,
                      ),
                    ],
                  ],
                ),
                if (meta.shortBaseAddress.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 2),
                  Text(
                    meta.shortBaseAddress,
                    style: tokens.monoStyle(
                      fontSize: 11.5,
                      color: tokens.textMuted,
                    ),
                  ),
                ],
              ],
            ),
          ),
          Tooltip(
            message: isActive
                ? context.l10n.switchOrLockToRenameActiveWallet
                : context.l10n.renameWalletFile,
            child: SyriusGhostButton(
              label: context.l10n.rename,
              onPressed: isActive
                  ? null
                  : () => unawaited(_showRenameWalletDialog(context, meta)),
            ),
          ),
          const SizedBox(width: 4),
          SyriusGhostButton(
            label: context.l10n.remove,
            color: tokens.error,
            onPressed: isActive
                ? () => NavigationUtils.push(context, const ResetWalletScreen())
                : () => unawaited(_confirmRemoveInactiveWallet(context, meta)),
          ),
        ],
      ),
    );
  }

  Widget _buildModesRow(
    BuildContext context,
    SyriusThemeTokens tokens,
    AppUiPreferencesNotifier uiPrefs,
  ) {
    final Widget labelColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          context.l10n.modes,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w500,
            color: tokens.textPrimary,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          context.l10n.autoShownWhenSelectedAddressOwnsOne,
          style: TextStyle(fontSize: 12, color: tokens.textMuted, height: 1.35),
        ),
      ],
    );

    Widget buildWrap(WrapAlignment alignment) => Wrap(
      spacing: 12,
      runSpacing: 8,
      alignment: alignment,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: <Widget>[
        _buildModeChipGroup(
          context,
          tokens,
          label: context.l10n.pillar,
          value: uiPrefs.pillarMode,
          onChanged: uiPrefs.setPillarMode,
        ),
        _buildModeChipGroup(
          context,
          tokens,
          label: context.l10n.sentinel,
          value: uiPrefs.sentinelMode,
          onChanged: uiPrefs.setSentinelMode,
        ),
        _buildModeChipGroup(
          context,
          tokens,
          label: context.l10n.sporks,
          value: uiPrefs.sporksMode,
          onChanged: uiPrefs.setSporksMode,
        ),
      ],
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          if (constraints.maxWidth < 680) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                labelColumn,
                const SizedBox(height: 10),
                buildWrap(WrapAlignment.start),
              ],
            );
          }
          return Row(
            children: <Widget>[
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 260),
                child: labelColumn,
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: buildWrap(WrapAlignment.end),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildModeChipGroup(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required String label,
    required FeatureDisplayMode value,
    required ValueChanged<FeatureDisplayMode> onChanged,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          label,
          style: TextStyle(fontSize: 12.5, color: tokens.textSecondary),
        ),
        const SizedBox(width: 6),
        SyriusSegmentedControl<FeatureDisplayMode>(
          compact: true,
          selected: value,
          onChanged: onChanged,
          options: <SyriusSegmentOption<FeatureDisplayMode>>[
            SyriusSegmentOption<FeatureDisplayMode>(
              value: FeatureDisplayMode.auto,
              label: context.l10n.auto,
            ),
            SyriusSegmentOption<FeatureDisplayMode>(
              value: FeatureDisplayMode.on,
              label: context.l10n.on,
            ),
            SyriusSegmentOption<FeatureDisplayMode>(
              value: FeatureDisplayMode.off,
              label: context.l10n.off,
            ),
          ],
        ),
      ],
    );
  }
}
