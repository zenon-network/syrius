part of 'settings_tab_child.dart';

/// Optional filesystem identity override used by tests to simulate a
/// case-sensitive filesystem when verifying case-only wallet rename collisions.
@visibleForTesting
bool Function(String pathA, String pathB)? debugWalletRenameIdenticalCheck;

/// Optional folder-open override used by tests to verify [OpenResult]
/// fallback and error reporting in `_openEmbeddedDataPath`.
@visibleForTesting
Future<OpenResult> Function(String path)? debugOpenEmbeddedDataPath;

String _formatRelativeAge(BuildContext context, int timestampMs) {
  final Duration diff = DateTime.now().difference(
    DateTime.fromMillisecondsSinceEpoch(timestampMs),
  );
  if (diff.isNegative || diff.inMinutes < 1) {
    return context.l10n.minutesCount(1);
  }
  if (diff.inMinutes < 60) {
    return context.l10n.minutesCount(diff.inMinutes);
  }
  if (diff.inHours < 24) {
    return context.l10n.hoursCount(diff.inHours);
  }
  return context.l10n.daysShortCount(diff.inDays);
}

/// Shared collapsible card section used across Settings panes.
class _SettingsCollapsibleCard extends StatefulWidget {
  const _SettingsCollapsibleCard({
    required this.title,
    required this.child,
    this.count,
    this.trailingSummary,
    this.trailingSummaryColor,
    this.expanded,
    this.onToggle,
  });

  final String title;
  final int? count;
  final String? trailingSummary;
  final Color? trailingSummaryColor;
  final Widget child;
  final bool? expanded;
  final VoidCallback? onToggle;

  @override
  State<_SettingsCollapsibleCard> createState() =>
      _SettingsCollapsibleCardState();
}

class _SettingsCollapsibleCardState extends State<_SettingsCollapsibleCard> {
  bool _internalExpanded = false;
  bool _hasExpanded = false;

  bool get _isExpanded => widget.expanded ?? _internalExpanded;

  void _handleToggle() {
    if (widget.onToggle != null) {
      widget.onToggle!();
    } else {
      setState(() => _internalExpanded = !_internalExpanded);
    }
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool expanded = _isExpanded;
    if (expanded) {
      _hasExpanded = true;
    }
    return SyriusCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          InkWell(
            onTap: _handleToggle,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              child: Row(
                children: <Widget>[
                  Flexible(
                    flex: 3,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Flexible(
                          child: Text(
                            widget.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: tokens.textPrimary,
                            ),
                          ),
                        ),
                        if (widget.count != null) ...<Widget>[
                          const SizedBox(width: 8),
                          Text(
                            '${widget.count}',
                            style: tokens.monoStyle(
                              fontSize: 12.5,
                              color: tokens.textMuted,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (widget.trailingSummary != null) ...<Widget>[
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 2,
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: Text(
                          widget.trailingSummary!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            color:
                                widget.trailingSummaryColor ?? tokens.textMuted,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ] else
                    const Spacer(),
                  Icon(
                    expanded
                        ? Icons.keyboard_arrow_down
                        : Icons.chevron_right_rounded,
                    size: 16,
                    color: tokens.textMuted,
                  ),
                ],
              ),
            ),
          ),
          if (_hasExpanded)
            Visibility(
              visible: expanded,
              maintainState: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Divider(height: 1, color: tokens.border),
                  Padding(
                    padding: const EdgeInsets.all(18),
                    child: widget.child,
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _SettingsRow extends StatelessWidget {
  const _SettingsRow({
    required this.title,
    required this.trailing,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final Widget trailing;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                    color: tokens.textPrimary,
                  ),
                ),
                if (subtitle != null) ...<Widget>[
                  const SizedBox(height: 3),
                  Text(
                    subtitle!,
                    style: TextStyle(
                      fontSize: 12,
                      color: tokens.textMuted,
                      height: 1.35,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 16),
          trailing,
        ],
      ),
    );
  }
}

// =============================================================================
// 1. ADDRESSES (Screen 35)
// =============================================================================

class _AddressesSettingsPane extends StatelessWidget {
  const _AddressesSettingsPane();

  void _onDefaultAddressChanged(
    BuildContext context,
    SettingsAddressesState state,
  ) {
    final String? next = state.selectedAddress;
    if (next == null) {
      return;
    }
    Provider.of<SelectedAddressNotifier>(
      context,
      listen: false,
    ).changeSelectedAddress(next);
    context.read<PlasmaBeneficiaryAddressCubit>().changeAddress(next);
    final Address parsed = Address.parse(next);
    context.read<AccountChainStatsBloc>().add(
      FetchRequestData(address: parsed),
    );
    final bool showAllActivity =
        Provider.of<ShellNavigationController?>(
          context,
          listen: false,
        )?.dashboardAllAddressesFilter.value ??
        false;
    context.read<LatestTransactionsBloc>().add(
      showAllActivity
          ? const InfiniteListRefreshRequested()
          : InfiniteListRefreshRequested(address: parsed),
    );
    context.read<PendingTransactionsBloc>().add(
      InfiniteListRefreshRequested(address: parsed),
    );
    // Refresh lazy MainAppContainer FetchBlocs ONLY when already instantiated
    // (or provided via `.value`). If a lazy provider has not been created yet,
    // `changeSelectedAddress(next)` above already updated `kSelectedAddress`,
    // so calling `context.read<T>()` here would trigger `create:`'s initial
    // `FetchRequestData(next)` AND immediately dispatch a duplicate second one.
    _refreshFetchBlocIfInitialized<PillarRewardsHistoryBloc>(context, parsed);
    _refreshFetchBlocIfInitialized<SentinelRewardsHistoryBloc>(context, parsed);
    _refreshFetchBlocIfInitialized<StakingRewardsHistoryBloc>(context, parsed);
    _refreshFetchBlocIfInitialized<PillarsByOwnerBloc>(context, parsed);
    _refreshFetchBlocIfInitialized<DelegationStatsBloc>(context, parsed);
  }

  static void _refreshFetchBlocIfInitialized<T extends FetchBloc<Object>>(
    BuildContext context,
    Address address,
  ) {
    InheritedContext<T?>? providerElement;
    context.visitAncestorElements((Element element) {
      if (element case final InheritedContext<T?> inherited
          when element is! InheritedContext<Never?>) {
        providerElement = inherited;
        return false;
      }
      return true;
    });
    final InheritedContext<T?>? found = providerElement;
    if (found != null && found.hasValue) {
      final T? bloc = found.value;
      if (bloc != null) {
        bloc.add(FetchRequestData(address: address));
      }
    }
  }

  void _onLabelError(BuildContext context, SettingsAddressesState state) {
    final SettingsAddressLabelError? error = state.labelError;
    if (error == null) {
      return;
    }
    final String failedLabel = state.failedLabel ?? '';
    switch (error) {
      case SettingsAddressLabelError.empty:
        unawaited(
          NotificationUtils.sendNotificationError(
            context.l10n.labelCannotBeEmpty,
            context.l10n.errorChangingAddressLabel,
          ),
        );
      case SettingsAddressLabelError.tooLong:
        unawaited(
          NotificationUtils.sendNotificationError(
            context.l10n.labelExceedsMaxLength(
              failedLabel,
              failedLabel.length,
              kAddressLabelMaxLength,
            ),
            context.l10n.labelHasTooManyCharacters(kAddressLabelMaxLength),
          ),
        );
      case SettingsAddressLabelError.alreadyExists:
        unawaited(
          NotificationUtils.sendNotificationError(
            context.l10n.labelAlreadyExistsInDatabase(failedLabel),
            context.l10n.labelAlreadyExists,
          ),
        );
      case SettingsAddressLabelError.unexpected:
        unawaited(
          NotificationUtils.sendNotificationError(
            state.labelErrorCause ?? Exception('Failed to update label'),
            context.l10n.errorChangingAddressLabel,
          ),
        );
    }
  }

  Future<void> _showEditLabelDialog(
    BuildContext context, {
    required String address,
    required String currentLabel,
    required Map<String, String> existingLabels,
  }) async {
    final SettingsAddressesBloc bloc = context.read<SettingsAddressesBloc>();
    await showSyriusBlurredDialog<void>(
      context: context,
      maxWidth: 400,
      builder: (_) => _EditAddressLabelDialog(
        address: address,
        currentLabel: currentLabel,
        existingLabels: existingLabels,
        bloc: bloc,
      ),
    );
  }

  Future<void> _showAddContactDialog(
    BuildContext context, {
    String? initialAddress,
    String? initialName,
  }) async {
    final AppUiPreferencesNotifier prefs = context
        .read<AppUiPreferencesNotifier>();
    await showSyriusBlurredDialog<void>(
      context: context,
      maxWidth: 440,
      builder: (_) => _ContactEditorDialog(
        prefs: prefs,
        initialAddress: initialAddress,
        initialName: initialName,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final AppUiPreferencesNotifier uiPrefs = context
        .watch<AppUiPreferencesNotifier>();
    context.watch<SelectedAddressNotifier>();
    final Map<String, String> contacts = uiPrefs.contacts;

    return MultiBlocListener(
      listeners: <SingleChildWidget>[
        BlocListener<SettingsAddressesBloc, SettingsAddressesState>(
          listenWhen:
              (SettingsAddressesState prev, SettingsAddressesState curr) =>
                  prev.defaultAddressChangeNonce !=
                  curr.defaultAddressChangeNonce,
          listener: _onDefaultAddressChanged,
        ),
        BlocListener<SettingsAddressesBloc, SettingsAddressesState>(
          listenWhen:
              (SettingsAddressesState prev, SettingsAddressesState curr) =>
                  prev.labelUpdateNonce != curr.labelUpdateNonce &&
                  curr.labelError != null,
          listener: _onLabelError,
        ),
        BlocListener<SettingsAddressesBloc, SettingsAddressesState>(
          listenWhen:
              (SettingsAddressesState prev, SettingsAddressesState curr) =>
                  prev.generateErrorNonce != curr.generateErrorNonce &&
                  curr.generateError != null,
          listener: (BuildContext context, SettingsAddressesState state) {
            unawaited(
              NotificationUtils.sendNotificationError(
                state.generateError!,
                context.l10n.errorWhileGeneratingNewAddress,
              ),
            );
          },
        ),
      ],
      child: BlocBuilder<SettingsAddressesBloc, SettingsAddressesState>(
        builder: (BuildContext context, SettingsAddressesState state) {
          final String? activeAddr = kSelectedAddress ?? state.selectedAddress;
          final int selectedIndex = activeAddr == null
              ? 0
              : state.addresses.indexOf(activeAddr);
          final String selectedLabel =
              state.addressLabels[activeAddr] ??
              context.l10n.addressNumber(
                selectedIndex >= 0 ? selectedIndex + 1 : 1,
              );

          final List<MapEntry<String, String>> contactEntries = contacts.entries
              .toList(growable: false);
          final Divider rowDivider = Divider(height: 1, color: tokens.border);

          return LayoutBuilder(
            builder: (BuildContext context, BoxConstraints box) {
              final bool compact = box.maxWidth < 600;
              final double balWidth = compact ? 84 : 120;
              final double balGap = compact ? 8 : 16;

              return CustomScrollView(
                slivers: <Widget>[
                  SliverToBoxAdapter(
                    child: _buildAddressesCardHeader(
                      context,
                      tokens,
                      state,
                      hasBody:
                          state.status == SettingsAddressesStatus.loading ||
                          state.addresses.isNotEmpty,
                    ),
                  ),
                  if (state.status == SettingsAddressesStatus.loading)
                    SliverToBoxAdapter(
                      child: Container(
                        decoration: BoxDecoration(
                          color: tokens.surface,
                          borderRadius: const BorderRadius.vertical(
                            bottom: Radius.circular(8),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            rowDivider,
                            const Padding(
                              padding: EdgeInsets.all(24),
                              child: SyriusLoadingWidget(),
                            ),
                          ],
                        ),
                      ),
                    )
                  else if (state.addresses.isNotEmpty)
                    BlocBuilder<MultipleBalanceBloc, MultipleBalanceState>(
                      builder: (_, MultipleBalanceState balState) {
                        final Map<String, AccountInfo> balances =
                            balState.data ?? const <String, AccountInfo>{};
                        final int lastIndex = state.addresses.length - 1;
                        return SliverList.builder(
                          itemCount: state.addresses.length,
                          itemBuilder: (BuildContext context, int index) {
                            final bool isLast = index == lastIndex;
                            return Material(
                              color: tokens.surface,
                              borderRadius: isLast
                                  ? const BorderRadius.vertical(
                                      bottom: Radius.circular(8),
                                    )
                                  : BorderRadius.zero,
                              clipBehavior: isLast ? Clip.antiAlias : Clip.none,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: <Widget>[
                                  rowDivider,
                                  _buildAddressRow(
                                    context,
                                    tokens,
                                    state: state,
                                    uiPrefs: uiPrefs,
                                    balances: balances,
                                    index: index,
                                    compact: compact,
                                    balWidth: balWidth,
                                    balGap: balGap,
                                  ),
                                ],
                              ),
                            );
                          },
                        );
                      },
                    ),
                  const SliverToBoxAdapter(child: SizedBox(height: 14)),
                  SliverToBoxAdapter(
                    child: _buildContactsCardHeader(
                      context,
                      tokens,
                      contactEntries.length,
                    ),
                  ),
                  if (contactEntries.isEmpty)
                    SliverToBoxAdapter(
                      child: Container(
                        decoration: BoxDecoration(
                          color: tokens.surface,
                          borderRadius: const BorderRadius.vertical(
                            bottom: Radius.circular(8),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            rowDivider,
                            Padding(
                              padding: const EdgeInsets.all(20),
                              child: Text(
                                context.l10n.noneYet,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: tokens.textMuted,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  else
                    SliverList.builder(
                      itemCount: contactEntries.length,
                      itemBuilder: (BuildContext context, int index) {
                        final bool isLast = index == contactEntries.length - 1;
                        return Material(
                          color: tokens.surface,
                          borderRadius: isLast
                              ? const BorderRadius.vertical(
                                  bottom: Radius.circular(8),
                                )
                              : BorderRadius.zero,
                          clipBehavior: isLast ? Clip.antiAlias : Clip.none,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              rowDivider,
                              _buildContactRow(
                                context,
                                tokens,
                                uiPrefs,
                                contactEntries[index],
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  const SliverToBoxAdapter(child: SizedBox(height: 14)),
                  SliverToBoxAdapter(
                    child: _buildAccountChainCard(
                      context,
                      tokens,
                      selectedLabel,
                    ),
                  ),
                  const SliverToBoxAdapter(child: SizedBox(height: 16)),
                ],
              );
            },
          );
        },
      ),
    );
  }

  Widget _buildAddressesCardHeader(
    BuildContext context,
    SyriusThemeTokens tokens,
    SettingsAddressesState state, {
    required bool hasBody,
  }) {
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: hasBody
            ? const BorderRadius.vertical(top: Radius.circular(8))
            : BorderRadius.circular(8),
      ),
      padding: const EdgeInsets.fromLTRB(18, 12, 14, 12),
      child: Row(
        children: <Widget>[
          Text(
            context.l10n.yourAddresses,
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w600,
              color: tokens.textPrimary,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '${state.addresses.length}',
            style: tokens.monoStyle(fontSize: 12.5, color: tokens.textMuted),
          ),
          const Spacer(),
          SyriusPillButton(
            label: context.l10n.addAddress,
            icon: Icons.add,
            compact: true,
            onPressed: () {
              context.read<SettingsAddressesBloc>().add(
                const SettingsAddressesGenerateRequested(count: 1),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildAddressRow(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required SettingsAddressesState state,
    required AppUiPreferencesNotifier uiPrefs,
    required Map<String, AccountInfo> balances,
    required int index,
    required bool compact,
    required double balWidth,
    required double balGap,
  }) {
    final String addr = state.addresses[index];
    final bool selected = addr == state.selectedAddress;
    final String defaultName = context.l10n.addressNumber(index + 1);
    final String label = state.addressLabels[addr] ?? defaultName;
    final bool hasCustomLabel = label != defaultName;
    final AccountInfo? info = balances[addr];
    final String znnVal = uiPrefs.hideBalances
        ? '••••'
        : (info?.getBalance(kZnnCoin.tokenStandard) ?? BigInt.zero).addDecimals(
            coinDecimals,
          );
    final String qsrVal = uiPrefs.hideBalances
        ? '••••'
        : (info?.getBalance(kQsrCoin.tokenStandard) ?? BigInt.zero).addDecimals(
            coinDecimals,
          );

    return InkWell(
      onTap: () {
        context.read<SettingsAddressesBloc>().add(
          SettingsAddressesDefaultChanged(address: addr),
        );
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
        child: Row(
          children: <Widget>[
            SyriusRadioDot(selected: selected),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: <Widget>[
                      Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                          color: tokens.textPrimary,
                        ),
                      ),
                      if (hasCustomLabel)
                        Text(
                          defaultName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: tokens.textMuted,
                          ),
                        ),
                      if (selected)
                        SyriusStatusBadge(
                          label: context.l10n.selected,
                          tone: SyriusBadgeTone.success,
                        ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    addr,
                    overflow: TextOverflow.ellipsis,
                    style: tokens.monoStyle(
                      fontSize: 11.5,
                      color: tokens.textMuted,
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(width: balGap),
            SizedBox(
              width: balWidth,
              child: Text(
                '$znnVal ${kZnnCoin.symbol}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: tokens.monoStyle(
                  fontWeight: FontWeight.w500,
                  color: tokens.textPrimary,
                ),
              ),
            ),
            SizedBox(width: balGap),
            SizedBox(
              width: balWidth,
              child: Text(
                '$qsrVal ${kQsrCoin.symbol}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: tokens.monoStyle(color: tokens.textSecondary),
              ),
            ),
            SizedBox(width: compact ? 4 : 12),
            IconButton(
              tooltip: context.l10n.edit,
              iconSize: 15,
              splashRadius: 16,
              color: tokens.textMuted,
              onPressed: () => unawaited(
                _showEditLabelDialog(
                  context,
                  address: addr,
                  currentLabel: label,
                  existingLabels: state.addressLabels,
                ),
              ),
              icon: const Icon(Icons.edit_outlined),
            ),
            IconButton(
              tooltip: context.l10n.copyAddress,
              iconSize: 15,
              splashRadius: 16,
              color: tokens.textMuted,
              onPressed: () => ClipboardUtils.copyToClipboard(addr, context),
              icon: const Icon(Icons.copy_rounded),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildContactsCardHeader(
    BuildContext context,
    SyriusThemeTokens tokens,
    int contactCount,
  ) {
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(8)),
      ),
      padding: const EdgeInsets.fromLTRB(18, 12, 14, 12),
      child: Row(
        children: <Widget>[
          Text(
            context.l10n.contacts,
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w600,
              color: tokens.textPrimary,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '$contactCount',
            style: tokens.monoStyle(fontSize: 12.5, color: tokens.textMuted),
          ),
          const Spacer(),
          SyriusPillButton(
            label: context.l10n.addContact,
            icon: Icons.add,
            compact: true,
            onPressed: () => unawaited(_showAddContactDialog(context)),
          ),
        ],
      ),
    );
  }

  Widget _buildContactRow(
    BuildContext context,
    SyriusThemeTokens tokens,
    AppUiPreferencesNotifier uiPrefs,
    MapEntry<String, String> entry,
  ) {
    final int? lastUsedMs = uiPrefs.lastUsedTimestampFor(entry.key);
    final String lastUsedText = lastUsedMs != null
        ? context.l10n.lastSentAgo(_formatRelativeAge(context, lastUsedMs))
        : '—';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: 140,
            child: Text(
              entry.value,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
                color: tokens.textPrimary,
              ),
            ),
          ),
          Expanded(
            child: Text(
              entry.key,
              overflow: TextOverflow.ellipsis,
              style: tokens.monoStyle(
                fontSize: 12,
                color: tokens.textSecondary,
              ),
            ),
          ),
          const SizedBox(width: 12),
          SizedBox(
            width: 145,
            child: Text(
              lastUsedText,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
              style: TextStyle(fontSize: 12, color: tokens.textMuted),
            ),
          ),
          const SizedBox(width: 14),
          SyriusPillButton(
            label: context.l10n.send,
            compact: true,
            height: 28,
            onPressed: () {
              Provider.of<ShellNavigationController?>(
                context,
                listen: false,
              )?.requestTransfer(
                mode: TransferMode.send,
                recipientAddress: entry.key,
              );
            },
          ),
          IconButton(
            tooltip: context.l10n.edit,
            iconSize: 15,
            splashRadius: 16,
            color: tokens.textMuted,
            onPressed: () => unawaited(
              _showAddContactDialog(
                context,
                initialAddress: entry.key,
                initialName: entry.value,
              ),
            ),
            icon: const Icon(Icons.edit_outlined),
          ),
          IconButton(
            tooltip: context.l10n.delete,
            iconSize: 15,
            splashRadius: 16,
            color: tokens.textMuted,
            onPressed: () => unawaited(uiPrefs.removeContact(entry.key)),
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      ),
    );
  }

  Widget _buildAccountChainCard(
    BuildContext context,
    SyriusThemeTokens tokens,
    String selectedLabel,
  ) {
    return BlocBuilder<AccountChainStatsBloc, FetchState<AccountChainStats>>(
      builder:
          (BuildContext context, FetchState<AccountChainStats> statsState) {
            final String summary =
                statsState is FetchPopulated<AccountChainStats>
                ? context.l10n.blocksCount(statsState.data.blockCount)
                : '';
            return _SettingsCollapsibleCard(
              title: context.l10n.accountChainOf(selectedLabel),
              trailingSummary: summary,
              child: switch (statsState) {
                FetchInitial<AccountChainStats>() =>
                  const SyriusLoadingWidget(),
                FetchFailure<AccountChainStats>(
                  :final SyriusException exception,
                ) =>
                  SyriusErrorWidget(
                    exception is EmptyAccountChainException
                        ? context.l10n.emptyAccountChain
                        : exception,
                  ),
                FetchPopulated<AccountChainStats>(
                  :final AccountChainStats data,
                ) =>
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      SyriusKeyValueRow(
                        label: context.l10n.accountChainHeight,
                        labelWidth: 160,
                        value: Text(
                          '${data.blockCount}',
                          style: tokens.monoStyle(color: tokens.textPrimary),
                        ),
                      ),
                      SyriusKeyValueRow(
                        label: context.l10n.blockHash,
                        labelWidth: 160,
                        value: Row(
                          children: <Widget>[
                            Expanded(
                              child: Text(
                                data.firstHash.toString(),
                                overflow: TextOverflow.ellipsis,
                                style: tokens.monoStyle(
                                  fontSize: 12,
                                  color: tokens.textSecondary,
                                ),
                              ),
                            ),
                            CopyToClipboardButton(data.firstHash.toString()),
                          ],
                        ),
                      ),
                    ],
                  ),
              },
            );
          },
    );
  }
}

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
        final String newestText = nodeRel != null
            ? nodeRel.publishedAt != null
                  ? '${nodeRel.tagName}  '
                        '${_releaseDateFormat.format(nodeRel.publishedAt!)}'
                  : nodeRel.tagName
            : '—';
        final String checkedText = lastCheckedAt != null
            ? _checkedTimeFormat.format(lastCheckedAt)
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
                _intFormat.format(spork.enforcementHeight),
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

// =============================================================================
// 3. SECURITY (Screen 31)
// =============================================================================

class _SecuritySettingsPane extends StatefulWidget {
  const _SecuritySettingsPane({
    required this.onChangeAutoLockTime,
    required this.onStepperNotificationSeeMorePressed,
  });

  final VoidCallback onChangeAutoLockTime;
  final VoidCallback onStepperNotificationSeeMorePressed;

  @override
  State<_SecuritySettingsPane> createState() => _SecuritySettingsPaneState();
}

class _SecuritySettingsPaneState extends State<_SecuritySettingsPane> {
  final TextEditingController _signMsgController = TextEditingController();
  final TextEditingController _verifyMsgController = TextEditingController();
  final TextEditingController _verifySigController = TextEditingController();
  final TextEditingController _verifyPubKeyController = TextEditingController();
  final TextEditingController _verifyFileHashController =
      TextEditingController();
  final TextEditingController _verifyFilePubKeyController =
      TextEditingController();
  final GlobalKey<SelectFileWidgetState> _signFileKey =
      GlobalKey<SelectFileWidgetState>();
  final GlobalKey<SelectFileWidgetState> _verifyFileKey =
      GlobalKey<SelectFileWidgetState>();
  String? _signFilePath;
  String? _verifyFilePath;

  @override
  void dispose() {
    _signMsgController.dispose();
    _verifyMsgController.dispose();
    _verifySigController.dispose();
    _verifyPubKeyController.dispose();
    _verifyFileHashController.dispose();
    _verifyFilePubKeyController.dispose();
    super.dispose();
  }

  List<SyriusSegmentOption<int>> _buildLockOptions(
    BuildContext context,
    int activeMinutes,
  ) {
    final int normalized = activeMinutes <= 0 ? 0 : activeMinutes;
    final List<int> positiveValues = <int>[5, 15, 60];
    if (normalized > 0 && !positiveValues.contains(normalized)) {
      positiveValues
        ..add(normalized)
        ..sort();
    }
    return <SyriusSegmentOption<int>>[
      for (final int m in positiveValues)
        SyriusSegmentOption<int>(
          value: m,
          label: m % 60 == 0
              ? context.l10n.hoursCount(m ~/ 60)
              : context.l10n.minutesCount(m),
        ),
      SyriusSegmentOption<int>(value: 0, label: context.l10n.onClose),
    ];
  }

  List<SyriusSegmentOption<int>> _buildEraseOptions(
    BuildContext context,
    double activeAttempts,
  ) {
    final int rounded = activeAttempts.round();
    final int normalized = rounded <= 0 ? 0 : rounded;
    final List<int> positiveValues = <int>[3, 5, 10];
    if (normalized > 0 && !positiveValues.contains(normalized)) {
      positiveValues
        ..add(normalized)
        ..sort();
    }
    return <SyriusSegmentOption<int>>[
      SyriusSegmentOption<int>(value: 0, label: context.l10n.off),
      for (final int attempts in positiveValues)
        SyriusSegmentOption<int>(value: attempts, label: '$attempts'),
    ];
  }

  String _biometricsTitle(BuildContext context) {
    if (Platform.isMacOS) {
      return context.l10n.unlockWithTouchId;
    }
    if (Platform.isWindows) {
      return context.l10n.unlockWithWindowsHello;
    }
    return context.l10n.unlockWithBiometrics;
  }

  Widget _buildPasteField({
    required TextEditingController controller,
    required String hintText,
  }) {
    return TextField(
      controller: controller,
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        hintText: hintText,
        suffixIcon: PasteContentButton(
          controller: controller,
          onPasted: (_) {
            if (mounted) {
              setState(() {});
            }
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;

    return MultiBlocListener(
      listeners: <SingleChildWidget>[
        BlocListener<SettingsSecurityBloc, SettingsSecurityState>(
          listenWhen:
              (SettingsSecurityState prev, SettingsSecurityState curr) =>
                  prev.autoLockConfirmedNonce != curr.autoLockConfirmedNonce,
          listener: (_, _) => widget.onChangeAutoLockTime(),
        ),
        BlocListener<SettingsSecurityBloc, SettingsSecurityState>(
          listenWhen:
              (SettingsSecurityState prev, SettingsSecurityState curr) =>
                  prev.messageVerifiedNonce != curr.messageVerifiedNonce,
          listener: (_, _) {
            setState(() {
              _verifyMsgController.clear();
              _verifySigController.clear();
              _verifyPubKeyController.clear();
            });
          },
        ),
        BlocListener<SettingsSecurityBloc, SettingsSecurityState>(
          listenWhen:
              (SettingsSecurityState prev, SettingsSecurityState curr) =>
                  prev.fileSignedNonce != curr.fileSignedNonce,
          listener: (_, _) {
            setState(() {
              _signFilePath = null;
              _signFileKey.currentState?.resetMessageToUser();
            });
          },
        ),
        BlocListener<SettingsSecurityBloc, SettingsSecurityState>(
          listenWhen:
              (SettingsSecurityState prev, SettingsSecurityState curr) =>
                  prev.fileVerifiedNonce != curr.fileVerifiedNonce,
          listener: (_, _) {
            setState(() {
              _verifyFilePath = null;
              _verifyFileKey.currentState?.resetMessageToUser();
              _verifyFileHashController.clear();
              _verifyFilePubKeyController.clear();
            });
          },
        ),
        BlocListener<SettingsBackupCubit, SettingsBackupState>(
          listener: (BuildContext context, SettingsBackupState state) {
            if (state case SettingsBackupSeedLoaded(:final String seed)) {
              NavigationUtils.push(
                context,
                ExportWalletInfoScreen(seed, backupWalletFlow: true),
              );
            } else if (state case SettingsBackupFailure(:final Object error)) {
              unawaited(
                NotificationUtils.sendNotificationError(
                  error,
                  context.l10n.errorAccessingWalletForBackup,
                ),
              );
            }
          },
        ),
      ],
      child: BlocBuilder<SettingsSecurityBloc, SettingsSecurityState>(
        builder: (BuildContext context, SettingsSecurityState state) {
          final SettingsSecurityBloc secBloc = context
              .read<SettingsSecurityBloc>();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              SyriusCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: <Widget>[
                    _SettingsRow(
                      title: context.l10n.lockAfter,
                      subtitle: context.l10n.ofInactivity,
                      trailing: SyriusSegmentedControl<int>(
                        selected: state.autoLockMinutes <= 0
                            ? 0
                            : state.autoLockMinutes,
                        enabled: !state.isConfirmingAutoLock,
                        onChanged: (int minutes) {
                          secBloc
                            ..add(
                              SettingsSecurityAutoLockChanged(minutes: minutes),
                            )
                            ..add(
                              SettingsSecurityAutoLockConfirmed(
                                errorTitle: context
                                    .l10n
                                    .errorConfirmingAutoLockInterval,
                              ),
                            );
                        },
                        options: _buildLockOptions(
                          context,
                          state.autoLockMinutes,
                        ),
                      ),
                    ),
                    Divider(height: 1, color: tokens.border),
                    _SettingsRow(
                      title: _biometricsTitle(context),
                      subtitle: context.l10n.passwordStillWorksLater,
                      trailing: const Opacity(
                        opacity: 0.55,
                        child: Switch(value: false, onChanged: null),
                      ),
                    ),
                    Divider(height: 1, color: tokens.border),
                    _SettingsRow(
                      title: context.l10n.removeWalletAfterWrongPasswords,
                      subtitle: context.l10n.onByDefaultWalletDeletedAfterLimit,
                      trailing: SyriusSegmentedControl<int>(
                        selected: state.autoEraseAttempts.round() <= 0
                            ? 0
                            : state.autoEraseAttempts.round(),
                        enabled: !state.isConfirmingAutoErase,
                        onChanged: (int attempts) {
                          final double val = attempts.toDouble();
                          secBloc
                            ..add(
                              SettingsSecurityAutoEraseChanged(attempts: val),
                            )
                            ..add(
                              SettingsSecurityAutoEraseConfirmed(
                                attempts: val,
                                notificationTitle:
                                    context.l10n.autoEraseLimitChanged,
                                notificationDetails: attempts == 0
                                    ? context.l10n.off
                                    : context.l10n.autoEraseLimitNowAttempts(
                                        attempts.toString(),
                                      ),
                                errorTitle:
                                    context.l10n.errorConfirmingAutoEraseLimit,
                              ),
                            );
                        },
                        options: _buildEraseOptions(
                          context,
                          state.autoEraseAttempts,
                        ),
                      ),
                    ),
                    Divider(height: 1, color: tokens.border),
                    _SettingsRow(
                      title: context.l10n.password,
                      trailing: SyriusPillButton(
                        label: context.l10n.change,
                        compact: true,
                        onPressed: () {
                          NavigationUtils.push(
                            context,
                            ChangeWalletPasswordScreen(
                              onStepperNotificationSeeMorePressed:
                                  widget.onStepperNotificationSeeMorePressed,
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              BlocBuilder<SettingsBackupCubit, SettingsBackupState>(
                builder: (BuildContext context, SettingsBackupState bState) {
                  final bool canBackup =
                      bState.canBackup && bState is! SettingsBackupLoading;
                  return SyriusCard(
                    padding: EdgeInsets.zero,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Padding(
                          padding: const EdgeInsets.fromLTRB(18, 13, 18, 12),
                          child: Text(
                            context.l10n.backup,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: tokens.textPrimary,
                            ),
                          ),
                        ),
                        Divider(height: 1, color: tokens.border),
                        _SettingsRow(
                          title: context.l10n.seedPhrase,
                          subtitle: context.l10n.shownOnScreenInClear,
                          trailing: SyriusPillButton(
                            label: context.l10n.show,
                            icon: Icons.visibility_outlined,
                            compact: true,
                            onPressed: bState.canBackup
                                ? () => NavigationUtils.push(
                                    context,
                                    const DumpMnemonicScreen(),
                                  )
                                : null,
                          ),
                        ),
                        Divider(height: 1, color: tokens.border),
                        _SettingsRow(
                          title: context.l10n.seedVault,
                          subtitle: context.l10n.encryptedFileOfSeed,
                          trailing: SyriusPillButton(
                            label: context.l10n.export,
                            icon: Icons.download_outlined,
                            compact: true,
                            isLoading: bState is SettingsBackupLoading,
                            onPressed: canBackup
                                ? () => unawaited(
                                    context
                                        .read<SettingsBackupCubit>()
                                        .requestBackupSeed(),
                                  )
                                : null,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
              const SizedBox(height: 14),
              _SettingsCollapsibleCard(
                title: context.l10n.signAMessage,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    _buildPasteField(
                      controller: _signMsgController,
                      hintText: context.l10n.enterText,
                    ),
                    const SizedBox(height: 10),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: SyriusPillButton(
                        label: context.l10n.sign,
                        isLoading: state.isSigningMessage,
                        onPressed: _signMsgController.text.isNotEmpty
                            ? () {
                                secBloc.add(
                                  SettingsSecuritySignMessageRequested(
                                    message: _signMsgController.text,
                                    errorTitle:
                                        context.l10n.errorSigningMessage,
                                  ),
                                );
                              }
                            : null,
                      ),
                    ),
                    if (state.signedMessageSignature.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 12),
                      SyriusKeyValueRow(
                        label: context.l10n.signature,
                        labelWidth: 96,
                        value: Row(
                          children: <Widget>[
                            Expanded(
                              child: SelectableText(
                                state.signedMessageSignature,
                                style: tokens.monoStyle(fontSize: 11.5),
                              ),
                            ),
                            CopyToClipboardButton(state.signedMessageSignature),
                          ],
                        ),
                      ),
                      SyriusKeyValueRow(
                        label: context.l10n.publicKey,
                        labelWidth: 96,
                        value: Row(
                          children: <Widget>[
                            Expanded(
                              child: SelectableText(
                                state.signedMessagePublicKey,
                                style: tokens.monoStyle(fontSize: 11.5),
                              ),
                            ),
                            CopyToClipboardButton(state.signedMessagePublicKey),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),
              _SettingsCollapsibleCard(
                title: context.l10n.verifyASignature,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    _buildPasteField(
                      controller: _verifyMsgController,
                      hintText: context.l10n.enterMessage,
                    ),
                    const SizedBox(height: 10),
                    _buildPasteField(
                      controller: _verifySigController,
                      hintText: context.l10n.enterSignature,
                    ),
                    const SizedBox(height: 10),
                    _buildPasteField(
                      controller: _verifyPubKeyController,
                      hintText: context.l10n.enterPublicKey,
                    ),
                    const SizedBox(height: 12),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: SyriusPillButton(
                        label: context.l10n.verify,
                        isLoading: state.isVerifyingMessage,
                        onPressed:
                            _verifyMsgController.text.isNotEmpty &&
                                _verifySigController.text.isNotEmpty &&
                                _verifyPubKeyController.text.isNotEmpty
                            ? () {
                                secBloc.add(
                                  SettingsSecurityVerifyMessageRequested(
                                    message: _verifyMsgController.text,
                                    signature: _verifySigController.text,
                                    publicKey: _verifyPubKeyController.text,
                                    successTitle: context
                                        .l10n
                                        .messageVerifiedSuccessfully,
                                    successDetails: context.l10n
                                        .messageVerifiedWithSignature(
                                          _verifyMsgController.text,
                                          _verifySigController.text,
                                        ),
                                    invalidMessage:
                                        context.l10n.messageOrSignatureInvalid,
                                    errorTitle:
                                        context.l10n.errorVerifyingMessage,
                                  ),
                                );
                              }
                            : null,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              _SettingsCollapsibleCard(
                title: context.l10n.signFile,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    SelectFileWidget(
                      key: _signFileKey,
                      onPathFoundCallback: (String path) {
                        setState(() => _signFilePath = path);
                      },
                      textStyle: TextStyle(
                        fontSize: 13,
                        color: tokens.textSecondary,
                      ),
                    ),
                    if (_signFilePath != null) ...<Widget>[
                      const SizedBox(height: 10),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: SyriusPillButton(
                          label: context.l10n.signFile,
                          isLoading: state.isSigningFile,
                          onPressed: () {
                            secBloc.add(
                              SettingsSecuritySignFileRequested(
                                filePath: _signFilePath!,
                                errorTitle: context.l10n.errorSigningMessage,
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                    if (state.signedFileHash.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 12),
                      SyriusKeyValueRow(
                        label: context.l10n.signedHash,
                        labelWidth: 96,
                        value: Row(
                          children: <Widget>[
                            Expanded(
                              child: SelectableText(
                                state.signedFileHash,
                                style: tokens.monoStyle(fontSize: 11.5),
                              ),
                            ),
                            CopyToClipboardButton(state.signedFileHash),
                          ],
                        ),
                      ),
                      SyriusKeyValueRow(
                        label: context.l10n.publicKey,
                        labelWidth: 96,
                        value: Row(
                          children: <Widget>[
                            Expanded(
                              child: SelectableText(
                                state.signedFilePublicKey,
                                style: tokens.monoStyle(fontSize: 11.5),
                              ),
                            ),
                            CopyToClipboardButton(state.signedFilePublicKey),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),
              _SettingsCollapsibleCard(
                title: context.l10n.verifyFile,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    SelectFileWidget(
                      key: _verifyFileKey,
                      onPathFoundCallback: (String path) {
                        setState(() => _verifyFilePath = path);
                      },
                      textStyle: TextStyle(
                        fontSize: 13,
                        color: tokens.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 10),
                    _buildPasteField(
                      controller: _verifyFileHashController,
                      hintText: context.l10n.enterSignedHash,
                    ),
                    const SizedBox(height: 10),
                    _buildPasteField(
                      controller: _verifyFilePubKeyController,
                      hintText: context.l10n.enterPublicKey,
                    ),
                    const SizedBox(height: 12),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: SyriusPillButton(
                        label: context.l10n.verifyFile,
                        isLoading: state.isVerifyingFile,
                        onPressed:
                            _verifyFilePath != null &&
                                _verifyFileHashController.text.isNotEmpty &&
                                _verifyFilePubKeyController.text.isNotEmpty
                            ? () {
                                final String signedHash =
                                    _verifyFileHashController.text;
                                secBloc.add(
                                  SettingsSecurityVerifyFileRequested(
                                    filePath: _verifyFilePath!,
                                    signedHash: signedHash,
                                    publicKey: _verifyFilePubKeyController.text,
                                    successTitle: context
                                        .l10n
                                        .fileHashVerifiedSuccessfully,
                                    successDetails: context.l10n
                                        .fileHashVerifiedWithSignedHash(
                                          signedHash,
                                        ),
                                    invalidMessage:
                                        context.l10n.hashOrPublicKeyInvalid,
                                    errorTitle:
                                        context.l10n.errorVerifyingFileHash,
                                  ),
                                );
                              }
                            : null,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              _SettingsCollapsibleCard(
                title: context.l10n.removeWallet,
                trailingSummary: context.l10n.needsSeedOrSeedVault,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      context.l10n.eraseWalletFilesMakeSureBackup,
                      style: TextStyle(
                        fontSize: 13,
                        color: tokens.textSecondary,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 14),
                    SyriusPillButton(
                      label: context.l10n.removeWallet,
                      destructive: true,
                      onPressed: () => NavigationUtils.push(
                        context,
                        const ResetWalletScreen(),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

// =============================================================================
// 4. DISPLAY (Screen 32)
// =============================================================================

class _DisplaySettingsPane extends StatelessWidget {
  const _DisplaySettingsPane();

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final AppThemeNotifier themeNotifier = context.watch<AppThemeNotifier>();
    final TextScalingNotifier scaleNotifier = context
        .watch<TextScalingNotifier>();
    final AppUiPreferencesNotifier uiPrefs = context
        .watch<AppUiPreferencesNotifier>();
    final SettingsDisplayCubit displayCubit = context
        .read<SettingsDisplayCubit>();
    final int clientChainId = context.select(
      (NodeManagementBloc b) => b.state.clientChainId,
    );

    final ThemeMode currentTheme =
        themeNotifier.currentThemeMode ?? ThemeMode.dark;
    final TextScaling rawScale =
        scaleNotifier.currentTextScaling ?? TextScaling.normal;
    final TextScaling normalizedScale = switch (rawScale) {
      TextScaling.small => TextScaling.small,
      TextScaling.large || TextScaling.huge => TextScaling.large,
      TextScaling.normal || TextScaling.system => TextScaling.normal,
    };

    const List<MapEntry<String, String>> explorers = <MapEntry<String, String>>[
      MapEntry<String, String>('explorer.zenon.network', kExplorer),
      MapEntry<String, String>('zenonhub.io/explorer', kHubCommunityExplorer),
    ];

    final String activeExplorerLabel =
        explorers
            .where(
              (MapEntry<String, String> e) =>
                  e.value == uiPrefs.selectedExplorer,
            )
            .firstOrNull
            ?.key ??
        explorers.first.key;
    final bool onMainnet = clientChainId == kChainIdDefaultValue;

    return SyriusCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: <Widget>[
          _SettingsRow(
            title: context.l10n.theme,
            trailing: SyriusSegmentedControl<ThemeMode>(
              selected: currentTheme,
              onChanged: (ThemeMode mode) {
                themeNotifier.changeThemeMode(mode);
                unawaited(
                  displayCubit.confirmThemeMode(
                    themeMode: mode,
                    errorTitle: context.l10n.themeModeChangeFailed,
                  ),
                );
              },
              options: <SyriusSegmentOption<ThemeMode>>[
                SyriusSegmentOption<ThemeMode>(
                  value: ThemeMode.system,
                  label: context.l10n.system,
                ),
                SyriusSegmentOption<ThemeMode>(
                  value: ThemeMode.dark,
                  label: context.l10n.dark,
                ),
                SyriusSegmentOption<ThemeMode>(
                  value: ThemeMode.light,
                  label: context.l10n.light,
                ),
              ],
            ),
          ),
          Divider(height: 1, color: tokens.border),
          _SettingsRow(
            title: context.l10n.textSize,
            trailing: SyriusSegmentedControl<TextScaling>(
              selected: normalizedScale,
              onChanged: (TextScaling scale) {
                scaleNotifier.changeTextScaling(scale);
                unawaited(
                  displayCubit.confirmTextScaling(
                    textScaling: scale,
                    errorTitle: context.l10n.textScaleChangeFailed,
                  ),
                );
              },
              options: <SyriusSegmentOption<TextScaling>>[
                SyriusSegmentOption<TextScaling>(
                  value: TextScaling.small,
                  label: context.l10n.small,
                ),
                SyriusSegmentOption<TextScaling>(
                  value: TextScaling.normal,
                  label: context.l10n.defaultLabel,
                ),
                SyriusSegmentOption<TextScaling>(
                  value: TextScaling.large,
                  label: context.l10n.large,
                ),
              ],
            ),
          ),
          Divider(height: 1, color: tokens.border),
          _SettingsRow(
            title: context.l10n.language,
            trailing: Tooltip(
              message: context.l10n.englishOnlyLanguageAvailable,
              child: Container(
                height: 30,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: tokens.surfaceSubtle,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: tokens.border),
                ),
                child: Text(
                  context.l10n.english,
                  style: TextStyle(fontSize: 12.5, color: tokens.textSecondary),
                ),
              ),
            ),
          ),
          Divider(height: 1, color: tokens.border),
          _SettingsRow(
            title: context.l10n.menu,
            subtitle: context.l10n.iconsOnlyLabelsOnHover,
            trailing: SyriusSegmentedControl<bool>(
              selected: uiPrefs.sidebarExpanded,
              onChanged: (bool expanded) {
                uiPrefs.sidebarExpanded = expanded;
              },
              options: <SyriusSegmentOption<bool>>[
                SyriusSegmentOption<bool>(
                  value: false,
                  label: context.l10n.icons,
                ),
                SyriusSegmentOption<bool>(
                  value: true,
                  label: context.l10n.labels,
                ),
              ],
            ),
          ),
          Divider(height: 1, color: tokens.border),
          _SettingsRow(
            title: context.l10n.hideBalances,
            subtitle: context.l10n.alsoTheEyeOnHome,
            trailing: Switch(
              value: uiPrefs.hideBalances,
              onChanged: (bool v) => uiPrefs.hideBalances = v,
            ),
          ),
          Divider(height: 1, color: tokens.border),
          _SettingsRow(
            title: context.l10n.dollarValues,
            subtitle: context.l10n.znnAndQsrAtCoingeckoPrice,
            trailing: Switch(
              value: uiPrefs.showFiatValues,
              onChanged: (bool v) => uiPrefs.showFiatValues = v,
            ),
          ),
          Divider(height: 1, color: tokens.border),
          _SettingsRow(
            title: context.l10n.explorer,
            subtitle: context.l10n.linksFollowChainNoneOffChainOne,
            trailing: onMainnet
                ? SyriusPopupMenuButton<String>(
                    onSelected: uiPrefs.setSelectedExplorer,
                    options: explorers
                        .map(
                          (MapEntry<String, String> e) =>
                              SyriusPopupMenuOption<String>(
                                value: e.value,
                                label: e.key,
                                selected: e.value == uiPrefs.selectedExplorer,
                              ),
                        )
                        .toList(),
                    child: Container(
                      height: 30,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        color: tokens.surfaceSubtle,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: tokens.border),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(
                            activeExplorerLabel,
                            style: tokens.monoStyle(
                              fontSize: 12,
                              color: tokens.textPrimary,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Icon(
                            Icons.keyboard_arrow_down,
                            size: 14,
                            color: tokens.textMuted,
                          ),
                        ],
                      ),
                    ),
                  )
                : Container(
                    height: 30,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: tokens.surfaceSubtle,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: tokens.border),
                    ),
                    child: Text(
                      context.l10n.noneOffChainOne,
                      style: TextStyle(fontSize: 12, color: tokens.textMuted),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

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

// =============================================================================
// 6. APPS (Screen 34)
// =============================================================================

class _AppsSettingsPane extends StatelessWidget {
  const _AppsSettingsPane({required this.hasWeb3});

  final bool hasWeb3;

  Future<void> _showConnectLinkDialog(BuildContext context) async {
    final WalletConnectPairBloc pairBloc = context
        .read<WalletConnectPairBloc>();
    await showSyriusBlurredDialog<void>(
      context: context,
      builder: (_) => _ConnectWalletLinkDialog(pairBloc: pairBloc),
    );
  }

  void _disconnectSession(BuildContext context, String topic) {
    context.read<WalletConnectSessionsBloc>().add(
      WalletConnectSessionDisconnectRequested(topic: topic),
    );
  }

  void _deactivatePairing(BuildContext context, String topic) {
    context.read<WalletConnectPairingsBloc>().add(
      WalletConnectPairingDeactivateRequested(topic: topic),
    );
  }

  void _toggleClipboardWatcher(BuildContext context, {required bool enabled}) {
    final String status = enabled
        ? context.l10n.enabled
        : context.l10n.disabled;
    context.read<SettingsWalletOptionsBloc>().add(
      SettingsWalletOptionsClipboardWatcherToggled(
        enabled: enabled,
        notificationTitle: context.l10n.clipboardWatcherStatus(status),
        notificationDetails: context.l10n.clipboardWatcherPreferenceStatus(
          status,
        ),
        errorTitle: context.l10n.errorChangingClipboardWatcher,
      ),
    );
  }

  String _resolveSessionAddressLabel(SessionData session) {
    final Namespace? zenonNs = session.namespaces['zenon'];
    final List<String> accounts = zenonNs?.accounts ?? const <String>[];
    if (accounts.isEmpty) {
      return '—';
    }
    final String account = accounts.first;
    final List<String> parts = account.split(':');
    final String addr = parts.isNotEmpty ? parts.last : account;
    return kAddressLabelMap[addr] ?? (addr.length > 14 ? addr.short : addr);
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;

    if (!hasWeb3) {
      return SyriusCard(child: SyriusEmptyState(message: context.l10n.noneYet));
    }

    return MultiBlocListener(
      listeners: <SingleChildWidget>[
        BlocListener<WalletConnectSessionsBloc, WalletConnectSessionsState>(
          listenWhen:
              (
                WalletConnectSessionsState prev,
                WalletConnectSessionsState curr,
              ) => curr.error != null && prev.errorCount != curr.errorCount,
          listener: (BuildContext context, WalletConnectSessionsState state) {
            unawaited(
              NotificationUtils.sendNotificationError(
                state.error!,
                context.l10n.errorWhileDisconnectingSession,
              ),
            );
          },
        ),
        BlocListener<WalletConnectPairingsBloc, WalletConnectPairingsState>(
          listenWhen:
              (
                WalletConnectPairingsState prev,
                WalletConnectPairingsState curr,
              ) => curr.error != null && prev.errorCount != curr.errorCount,
          listener: (BuildContext context, WalletConnectPairingsState state) {
            unawaited(
              NotificationUtils.sendNotificationError(
                state.error!,
                context.l10n.errorWhileDeactivatingPairing,
              ),
            );
          },
        ),
        BlocListener<WalletConnectPairBloc, WalletConnectPairState>(
          listenWhen:
              (WalletConnectPairState prev, WalletConnectPairState curr) =>
                  curr.status == WalletConnectPairStatus.failure &&
                  curr.error != null &&
                  prev.errorCount != curr.errorCount,
          listener: (BuildContext context, WalletConnectPairState state) {
            unawaited(
              NotificationUtils.sendNotificationError(
                state.error!,
                context.l10n.pairingFailed,
              ),
            );
          },
        ),
      ],
      child: BlocBuilder<WalletConnectSessionsBloc, WalletConnectSessionsState>(
        builder: (BuildContext context, WalletConnectSessionsState sState) {
          return BlocBuilder<
            WalletConnectPairingsBloc,
            WalletConnectPairingsState
          >(
            builder: (BuildContext context, WalletConnectPairingsState pState) {
              final String wcSummary = context.l10n.sessionsAndPairingsCount(
                sState.sessions.length,
                pState.pairings.length,
              );

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  const WalletConnectFallbackBanner(),
                  _buildConnectedCard(context, tokens, sState),
                  const SizedBox(height: 14),
                  _SettingsCollapsibleCard(
                    title: context.l10n.walletConnect,
                    trailingSummary: wcSummary,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        if (platformCapabilities.supportsClipboardWatcher)
                          BlocBuilder<
                            SettingsWalletOptionsBloc,
                            SettingsWalletOptionsState
                          >(
                            builder:
                                (
                                  BuildContext context,
                                  SettingsWalletOptionsState wState,
                                ) {
                                  return Row(
                                    children: <Widget>[
                                      Expanded(
                                        child: Text(
                                          context.l10n.enableClipboardWatcher,
                                          style: TextStyle(
                                            fontSize: 13,
                                            color: tokens.textSecondary,
                                          ),
                                        ),
                                      ),
                                      Switch(
                                        value: wState.enableClipboardWatcher,
                                        onChanged: (bool enabled) =>
                                            _toggleClipboardWatcher(
                                              context,
                                              enabled: enabled,
                                            ),
                                      ),
                                    ],
                                  );
                                },
                          ),
                        if (pState.pairings.isNotEmpty) ...<Widget>[
                          Divider(height: 20, color: tokens.border),
                          for (final PairingInfo pairing in pState.pairings)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 5),
                              child: Row(
                                children: <Widget>[
                                  Expanded(
                                    child: Text(
                                      walletConnectDisplayValue(
                                        pairing.peerMetadata?.name,
                                        pairing.topic.short,
                                      ),
                                      style: TextStyle(
                                        fontSize: 13,
                                        color: tokens.textPrimary,
                                      ),
                                    ),
                                  ),
                                  SyriusGhostButton(
                                    label:
                                        pState.deactivatingTopics.contains(
                                          pairing.topic,
                                        )
                                        ? '...'
                                        : context.l10n.delete,
                                    onPressed:
                                        pState.deactivatingTopics.contains(
                                          pairing.topic,
                                        )
                                        ? null
                                        : () => _deactivatePairing(
                                            context,
                                            pairing.topic,
                                          ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ],
                    ),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }

  Widget _buildConnectedCard(
    BuildContext context,
    SyriusThemeTokens tokens,
    WalletConnectSessionsState sState,
  ) {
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
                  context.l10n.connected,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: tokens.textPrimary,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${sState.sessions.length}',
                  style: tokens.monoStyle(
                    fontSize: 12.5,
                    color: tokens.textMuted,
                  ),
                ),
                const Spacer(),
                SyriusPillButton(
                  label: context.l10n.connectByLink,
                  icon: Icons.add,
                  compact: true,
                  onPressed: () => unawaited(_showConnectLinkDialog(context)),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: tokens.border),
          if (sState.sessions.isEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                context.l10n.noneYet,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: tokens.textMuted),
              ),
            )
          else ...<Widget>[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
              child: Row(
                children: <Widget>[
                  Expanded(
                    flex: 3,
                    child: Text(
                      context.l10n.site.toUpperCase(),
                      style: tokens.microLabelStyle(),
                    ),
                  ),
                  Expanded(
                    flex: 2,
                    child: Text(
                      context.l10n.address.toUpperCase(),
                      style: tokens.microLabelStyle(),
                    ),
                  ),
                  Expanded(
                    flex: 2,
                    child: Text(
                      context.l10n.expires.toUpperCase(),
                      style: tokens.microLabelStyle(),
                    ),
                  ),
                  Expanded(
                    flex: 2,
                    child: Text(
                      context.l10n.via.toUpperCase(),
                      style: tokens.microLabelStyle(),
                    ),
                  ),
                  const SizedBox(width: 92),
                ],
              ),
            ),
            Divider(height: 1, color: tokens.border),
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                for (
                  int index = 0;
                  index < sState.sessions.length;
                  index++
                ) ...<Widget>[
                  if (index > 0) Divider(height: 1, color: tokens.border),
                  _buildSessionRow(
                    context,
                    tokens,
                    sState,
                    sState.sessions[index],
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSessionRow(
    BuildContext context,
    SyriusThemeTokens tokens,
    WalletConnectSessionsState sState,
    SessionData session,
  ) {
    final String site = walletConnectDisplayValue(
      session.peer.metadata.name,
      session.peer.metadata.url,
    );
    final String addressLabel = _resolveSessionAddressLabel(session);
    final bool disconnecting = sState.disconnectingTopics.contains(
      session.topic,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
      child: Row(
        children: <Widget>[
          Expanded(
            flex: 3,
            child: Row(
              children: <Widget>[
                SyriusTokenAvatar(symbol: site, size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    site,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      color: tokens.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            flex: 2,
            child: Text(
              addressLabel,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, color: tokens.textPrimary),
            ),
          ),
          Expanded(
            flex: 2,
            child: Text(
              formatWalletConnectExpiry(session.expiry),
              overflow: TextOverflow.ellipsis,
              style: tokens.monoStyle(
                fontSize: 12,
                color: tokens.textSecondary,
              ),
            ),
          ),
          Expanded(
            flex: 2,
            child: Text(
              context.l10n.walletConnect,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12.5, color: tokens.textMuted),
            ),
          ),
          SizedBox(
            width: 92,
            child: Align(
              alignment: Alignment.centerRight,
              child: SyriusGhostButton(
                label: disconnecting ? '...' : context.l10n.disconnect,
                onPressed: disconnecting
                    ? null
                    : () => _disconnectSession(context, session.topic),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// =============================================================================
// 7. ABOUT + LICENCES (Screens 36–37)
// =============================================================================

class _PackageLicenseInfo {
  const _PackageLicenseInfo({
    required this.name,
    required this.spdxLabel,
    required this.text,
  });

  final String name;
  final String spdxLabel;
  final String text;
}

String _detectSpdxLicense(String text) {
  final String lower = text.toLowerCase();
  if (lower.contains('apache license') ||
      lower.contains('apache-2.0') ||
      lower.contains('version 2.0, january 2004')) {
    return 'Apache-2.0';
  }
  if (lower.contains('neither the name of') ||
      lower.contains('specific prior written permission')) {
    return 'BSD-3-Clause';
  }
  if (lower.contains('redistribution and use in source and binary forms')) {
    return 'BSD-2-Clause';
  }
  if (lower.contains('permission is hereby granted, free of charge') ||
      lower.contains('mit license')) {
    return 'MIT';
  }
  if (lower.contains('mozilla public license')) {
    return 'MPL-2.0';
  }
  if (lower.contains('isc license') ||
      lower.contains('permission to use, copy, modify, and/or distribute')) {
    return 'ISC';
  }
  if (lower.contains('lesser general public license')) {
    return 'LGPL';
  }
  if (lower.contains('gnu general public license')) {
    return 'GPL';
  }
  if (lower.contains('zlib')) {
    return 'Zlib';
  }
  if (lower.contains('unlicense')) {
    return 'Unlicense';
  }
  return 'Custom';
}

List<_PackageLicenseInfo> _processPackageLicenses(
  List<(List<String>, List<String>)> rawEntries,
) {
  final Map<String, Set<String>> grouped = <String, Set<String>>{};
  for (final (List<String> packages, List<String> paragraphs) in rawEntries) {
    final String text = paragraphs.join('\n\n');
    for (final String pkg in packages) {
      grouped.putIfAbsent(pkg, () => <String>{}).add(text);
    }
  }
  final List<_PackageLicenseInfo> list =
      grouped.entries.map((MapEntry<String, Set<String>> e) {
        final String body = e.value.join('\n').trim();
        return _PackageLicenseInfo(
          name: e.key,
          spdxLabel: _detectSpdxLicense(body),
          text: body,
        );
      }).toList()..sort(
        (_PackageLicenseInfo a, _PackageLicenseInfo b) =>
            a.name.compareTo(b.name),
      );
  return list;
}

class _AboutSettingsPane extends StatefulWidget {
  const _AboutSettingsPane();

  @override
  State<_AboutSettingsPane> createState() => _AboutSettingsPaneState();
}

class _AboutSettingsPaneState extends State<_AboutSettingsPane> {
  Future<List<_PackageLicenseInfo>>? _licensesFuture;
  final ScrollController _licensesScrollController = ScrollController();
  bool _linksExpanded = false;
  bool _computerExpanded = false;
  bool _licencesExpanded = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      final AppUiPreferencesNotifier prefs = context
          .read<AppUiPreferencesNotifier>();
      final ReleaseUpdateService? releaseUpdates =
          Provider.of<ReleaseUpdateService?>(context, listen: false);
      if (prefs.autoCheckUpdates && releaseUpdates != null) {
        unawaited(releaseUpdates.checkNow());
      }
    });
  }

  @override
  void dispose() {
    _licensesScrollController.dispose();
    super.dispose();
  }

  static Future<List<_PackageLicenseInfo>> _loadPackageLicenses() async {
    final List<(List<String>, List<String>)> rawEntries =
        <(List<String>, List<String>)>[];
    await for (final LicenseEntry entry in LicenseRegistry.licenses) {
      rawEntries.add((
        entry.packages.toList(growable: false),
        <String>[
          for (final LicenseParagraph paragraph in entry.paragraphs)
            paragraph.text,
        ],
      ));
    }
    return await Isolate.run<List<_PackageLicenseInfo>>(
      () => _processPackageLicenses(rawEntries),
    );
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final AppUiPreferencesNotifier uiPrefs = context
        .watch<AppUiPreferencesNotifier>();
    final ReleaseUpdateService? releaseUpdates =
        Provider.of<ReleaseUpdateService?>(context);
    final List<MapEntry<String, String>> communityLinks =
        <MapEntry<String, String>>[
          MapEntry<String, String>(context.l10n.zenonNetwork, kWebsite),
          MapEntry<String, String>(
            context.l10n.zenonOrgCommunityForum,
            kOrgCommunityForum,
          ),
          MapEntry<String, String>(context.l10n.zenonTools, kTools),
          MapEntry<String, String>(
            context.l10n.zenonOrgCommunity,
            kOrgCommunityWebsite,
          ),
          MapEntry<String, String>(context.l10n.zenonHub, kHubCommunityWebsite),
          MapEntry<String, String>(context.l10n.zenonExplorer, kExplorer),
          MapEntry<String, String>(
            context.l10n.zenonHubExplorer,
            kHubCommunityExplorer,
          ),
          MapEntry<String, String>(context.l10n.zenonTwitter, kTwitter),
          MapEntry<String, String>(context.l10n.zenonDiscord, kDiscord),
          MapEntry<String, String>(context.l10n.zenonTelegram, kTelegram),
          MapEntry<String, String>(context.l10n.zenonMedium, kMedium),
          MapEntry<String, String>(context.l10n.zenonGithub, kGithub),
          MapEntry<String, String>(context.l10n.zenonBitcoinTalk, kBitcoinTalk),
          MapEntry<String, String>(context.l10n.zenonReddit, kReddit),
          MapEntry<String, String>(context.l10n.zenonYoutube, kYoutube),
          MapEntry<String, String>(context.l10n.zenonWiki, kWiki),
          MapEntry<String, String>(
            context.l10n.zenonOrgCommunityWiki,
            kOrgCommunityWiki,
          ),
          MapEntry<String, String>(context.l10n.zenonWhitepaper, kWhitepaper),
        ];

    return BlocBuilder<AboutBloc, AboutState>(
      builder: (BuildContext context, AboutState aboutState) {
        final bool isUsingEmbeddedNode = context.select(
          (NodeManagementBloc b) =>
              b.state.confirmedNode == kEmbeddedNode && !b.state.isDisconnected,
        );
        final AboutNodeInfo nodeInfo = aboutState is AboutPopulated
            ? aboutState.nodeInfo
            : const AboutNodeInfo();
        final String? detectedVer = isUsingEmbeddedNode
            ? nodeInfo.processInfo?.version
            : null;
        if (detectedVer != null &&
            releaseUpdates != null &&
            releaseUpdates.currentEmbeddedNodeVersion != detectedVer) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            releaseUpdates.setCurrentEmbeddedNodeVersion(detectedVer);
          });
        }
        final String shortCommit = gitCommitHash.length > 8
            ? gitCommitHash.substring(0, 8)
            : gitCommitHash;

        final Widget summaryCard = _buildSummaryCard(
          context,
          tokens,
          embeddedNodeVersion: detectedVer,
          shortCommit: shortCommit,
          releaseUpdates: releaseUpdates,
        );
        final Widget autoUpdatesCard = SyriusCard(
          padding: EdgeInsets.zero,
          child: _SettingsRow(
            title: context.l10n.automaticUpdateChecks,
            subtitle: context.l10n.checkGithubReleasesPeriodically,
            trailing: Switch(
              value: uiPrefs.autoCheckUpdates,
              onChanged: (bool enabled) {
                unawaited(uiPrefs.setAutoCheckUpdates(enabled));
                if (releaseUpdates != null) {
                  if (enabled) {
                    releaseUpdates.startPeriodicChecks();
                  } else {
                    releaseUpdates.stopPeriodicChecks();
                  }
                }
              },
            ),
          ),
        );
        final Widget linksCard = _buildLinksCard(
          context,
          tokens,
          communityLinks,
        );
        final Widget computerCard = _buildThisComputerCard(context, tokens);

        if (_licencesExpanded) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              summaryCard,
              const SizedBox(height: 12),
              autoUpdatesCard,
              const SizedBox(height: 12),
              linksCard,
              const SizedBox(height: 12),
              computerCard,
              const SizedBox(height: 12),
              Expanded(child: _buildExpandedLicencesCard(context, tokens)),
            ],
          );
        }

        return SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              summaryCard,
              const SizedBox(height: 12),
              autoUpdatesCard,
              const SizedBox(height: 12),
              linksCard,
              const SizedBox(height: 12),
              computerCard,
              const SizedBox(height: 12),
              _SettingsCollapsibleCard(
                title: context.l10n.licences,
                expanded: false,
                onToggle: () => setState(() {
                  _linksExpanded = false;
                  _computerExpanded = false;
                  _licencesExpanded = true;
                  _licensesFuture ??= _loadPackageLicenses();
                }),
                child: const SizedBox.shrink(),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildSummaryCard(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required String? embeddedNodeVersion,
    required String shortCommit,
    required ReleaseUpdateService? releaseUpdates,
  }) {
    final ReleaseInfo? syriusRel = releaseUpdates?.syriusRelease;
    final bool hasUpdate =
        (releaseUpdates?.hasSyriusUpdate ?? false) && syriusRel != null;
    final bool isChecking = releaseUpdates?.isChecking ?? false;

    return SyriusCard(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      child: SizedBox(
        width: double.infinity,
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 16,
          runSpacing: 12,
          children: <Widget>[
            Wrap(
              spacing: 24,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                const SyriusMetricBlock(label: 'Syrius', value: kWalletVersion),
                SyriusMetricBlock(
                  label: context.l10n.embeddedNode,
                  value: embeddedNodeVersion ?? '—',
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      context.l10n.build.toUpperCase(),
                      style: tokens.microLabelStyle(),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '$shortCommit · $gitCommitDate',
                      style: tokens.monoStyle(
                        fontSize: 12.5,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ],
                ),
              ],
            ),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                if (hasUpdate)
                  SyriusStatusBadge(
                    label: context.l10n.versionIsOut(syriusRel.version),
                    tone: SyriusBadgeTone.release,
                  ),
                SyriusPillButton(
                  label: context.l10n.whatChanged,
                  compact: true,
                  onPressed: () => unawaited(
                    NavigationUtils.openUrl(
                      syriusRel?.htmlUrl ?? kGithubReleasesLink,
                    ),
                  ),
                ),
                if (hasUpdate)
                  SyriusGradientButton(
                    label: context.l10n.downloadAndVerify,
                    icon: Icons.download_outlined,
                    height: 36,
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                    onPressed: () =>
                        unawaited(NavigationUtils.openUrl(syriusRel.htmlUrl)),
                  )
                else
                  SyriusGradientButton(
                    label: context.l10n.checkUpdate,
                    icon: Icons.refresh_rounded,
                    height: 36,
                    isLoading: isChecking,
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                    onPressed: releaseUpdates != null
                        ? () => unawaited(releaseUpdates.checkNow(force: true))
                        : () => unawaited(
                            NavigationUtils.openUrl(kGithubReleasesLink),
                          ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLinksCard(
    BuildContext context,
    SyriusThemeTokens tokens,
    List<MapEntry<String, String>> communityLinks,
  ) {
    return _SettingsCollapsibleCard(
      title: context.l10n.links,
      count: communityLinks.length,
      trailingSummary: context.l10n.docsExplorersCommunity,
      expanded: _linksExpanded,
      onToggle: () => setState(() {
        _linksExpanded = !_linksExpanded;
        if (_linksExpanded) {
          _licencesExpanded = false;
        }
      }),
      child: Wrap(
        spacing: 12,
        runSpacing: 10,
        children: communityLinks
            .map(
              (MapEntry<String, String> item) => SizedBox(
                width: 240,
                child: InkWell(
                  onTap: () => unawaited(NavigationUtils.openUrl(item.value)),
                  borderRadius: BorderRadius.circular(8),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 6,
                    ),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            item.key,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              color: tokens.textPrimary,
                            ),
                          ),
                        ),
                        Icon(
                          Icons.open_in_new,
                          size: 13,
                          color: tokens.textMuted,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            )
            .toList(),
      ),
    );
  }

  Widget _buildThisComputerCard(
    BuildContext context,
    SyriusThemeTokens tokens,
  ) {
    return _SettingsCollapsibleCard(
      title: context.l10n.thisComputer,
      trailingSummary: context.l10n.pathsPlatformWalletType,
      expanded: _computerExpanded,
      onToggle: () => setState(() {
        _computerExpanded = !_computerExpanded;
        if (_computerExpanded) {
          _licencesExpanded = false;
        }
      }),
      child: Column(
        children: <Widget>[
          _buildComputerPathRow(
            tokens,
            context.l10n.zenonMainDataPath,
            znnDefaultPaths.main.absolute.path,
          ),
          _buildComputerPathRow(
            tokens,
            context.l10n.syriusCachePath,
            znnDefaultPaths.cache.absolute.path,
          ),
          _buildComputerPathRow(
            tokens,
            context.l10n.syriusWalletPath,
            znnDefaultPaths.wallet.absolute.path,
          ),
          SyriusKeyValueRow(
            label: context.l10n.syriusWalletType,
            labelWidth: 165,
            value: Text(
              kWalletFile?.walletType ?? '-',
              style: tokens.monoStyle(fontSize: 12.5),
            ),
          ),
          SyriusKeyValueRow(
            label: context.l10n.zenonSdkVersion,
            labelWidth: 165,
            value: Text(znnSdkVersion, style: tokens.monoStyle(fontSize: 12.5)),
          ),
          SyriusKeyValueRow(
            label: context.l10n.clientHostname,
            labelWidth: 165,
            value: Text(
              Platform.localHostname,
              style: tokens.monoStyle(fontSize: 12.5),
            ),
          ),
          SyriusKeyValueRow(
            label: context.l10n.clientOperatingSystem,
            labelWidth: 165,
            value: Text(
              '${Platform.operatingSystem} '
              '(${Platform.numberOfProcessors} CPU)',
              style: tokens.monoStyle(fontSize: 12.5),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildExpandedLicencesCard(
    BuildContext context,
    SyriusThemeTokens tokens,
  ) {
    return SyriusCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          InkWell(
            onTap: () => setState(() => _licencesExpanded = false),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(8)),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              child: Row(
                children: <Widget>[
                  Text(
                    context.l10n.licences,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: tokens.textPrimary,
                    ),
                  ),
                  const Spacer(),
                  Icon(
                    Icons.keyboard_arrow_down,
                    size: 16,
                    color: tokens.textMuted,
                  ),
                ],
              ),
            ),
          ),
          Divider(height: 1, color: tokens.border),
          Expanded(
            child: FutureBuilder<List<_PackageLicenseInfo>>(
              future: _licensesFuture,
              builder:
                  (
                    BuildContext context,
                    AsyncSnapshot<List<_PackageLicenseInfo>> snap,
                  ) {
                    if (snap.connectionState == ConnectionState.waiting) {
                      return const Center(child: SyriusLoadingWidget());
                    }
                    final List<_PackageLicenseInfo> packages =
                        snap.data ?? const <_PackageLicenseInfo>[];
                    return Scrollbar(
                      controller: _licensesScrollController,
                      thumbVisibility: true,
                      child: ListView.separated(
                        controller: _licensesScrollController,
                        itemCount: packages.length,
                        separatorBuilder: (_, _) =>
                            Divider(height: 1, color: tokens.border),
                        itemBuilder: (BuildContext context, int index) {
                          final _PackageLicenseInfo pkg = packages[index];
                          return InkWell(
                            onTap: () {
                              unawaited(
                                showSyriusBlurredDialog<void>(
                                  context: context,
                                  maxWidth: 580,
                                  builder: (_) => SyriusModalShell(
                                    title: '${pkg.name} (${pkg.spdxLabel})',
                                    child: SelectableText(
                                      pkg.text,
                                      style: tokens.monoStyle(
                                        fontSize: 11.5,
                                        color: tokens.textSecondary,
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                                vertical: 10,
                              ),
                              child: Row(
                                children: <Widget>[
                                  Expanded(
                                    flex: 3,
                                    child: Text(
                                      pkg.name,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13,
                                        color: tokens.textPrimary,
                                      ),
                                    ),
                                  ),
                                  Expanded(
                                    flex: 2,
                                    child: Text(
                                      pkg.spdxLabel,
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        color: tokens.textSecondary,
                                      ),
                                    ),
                                  ),
                                  Icon(
                                    Icons.chevron_right_rounded,
                                    size: 15,
                                    color: tokens.textMuted,
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    );
                  },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildComputerPathRow(
    SyriusThemeTokens tokens,
    String label,
    String path,
  ) {
    return SyriusKeyValueRow(
      label: label,
      labelWidth: 165,
      value: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              path,
              overflow: TextOverflow.ellipsis,
              style: tokens.monoStyle(
                fontSize: 12,
                color: tokens.textSecondary,
              ),
            ),
          ),
          CopyToClipboardButton(path),
          IconButton(
            iconSize: 15,
            splashRadius: 15,
            color: tokens.textMuted,
            onPressed: () => unawaited(OpenFilex.open(path)),
            icon: const Icon(Icons.open_in_new),
          ),
        ],
      ),
    );
  }
}

// =============================================================================
// DIALOGS
// =============================================================================

class _EditAddressLabelDialog extends StatefulWidget {
  const _EditAddressLabelDialog({
    required this.address,
    required this.currentLabel,
    required this.existingLabels,
    required this.bloc,
  });

  final String address;
  final String currentLabel;
  final Map<String, String> existingLabels;
  final SettingsAddressesBloc bloc;

  @override
  State<_EditAddressLabelDialog> createState() =>
      _EditAddressLabelDialogState();
}

class _EditAddressLabelDialogState extends State<_EditAddressLabelDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.currentLabel);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String? _validate(BuildContext context, String raw) {
    final String trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return context.l10n.labelCannotBeEmpty;
    }
    if (trimmed.length > kAddressLabelMaxLength) {
      return context.l10n.labelHasTooManyCharacters(kAddressLabelMaxLength);
    }
    final bool duplicate = widget.existingLabels.entries.any(
      (MapEntry<String, String> e) =>
          e.key != widget.address && e.value == trimmed,
    );
    if (duplicate) {
      return context.l10n.labelAlreadyExists;
    }
    return null;
  }

  void _submit() {
    final String trimmed = _controller.text.trim();
    if (_validate(context, trimmed) != null) {
      return;
    }
    widget.bloc.add(
      SettingsAddressesLabelUpdated(address: widget.address, label: trimmed),
    );
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final String? error = _validate(context, _controller.text);
    final bool canSave = error == null;
    return SyriusModalShell(
      title: context.l10n.edit,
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
        controller: _controller,
        autofocus: true,
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) {
          if (canSave) {
            _submit();
          }
        },
        decoration: InputDecoration(
          hintText: context.l10n.addressLabel,
          errorText: error,
        ),
      ),
    );
  }
}

class _ContactEditorDialog extends StatefulWidget {
  const _ContactEditorDialog({
    required this.prefs,
    this.initialAddress,
    this.initialName,
  });

  final AppUiPreferencesNotifier prefs;
  final String? initialAddress;
  final String? initialName;

  @override
  State<_ContactEditorDialog> createState() => _ContactEditorDialogState();
}

class _ContactEditorDialogState extends State<_ContactEditorDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _addrCtrl;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.initialName ?? '');
    _addrCtrl = TextEditingController(text: widget.initialAddress ?? '');
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _addrCtrl.dispose();
    super.dispose();
  }

  Future<void> _onConfirm(String addr, String name) async {
    if (_isSaving) {
      return;
    }
    setState(() => _isSaving = true);
    final bool saved = await widget.prefs.replaceContact(
      originalAddress: widget.initialAddress ?? '',
      newAddress: addr,
      name: name,
    );
    if (!mounted) {
      return;
    }
    if (saved) {
      Navigator.of(context).pop();
    } else {
      setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool isEditing = widget.initialAddress != null;
    final String addr = _addrCtrl.text.trim();
    final String name = _nameCtrl.text.trim();
    final String? formatError = addr.isEmpty
        ? null
        : InputValidators.checkAddress(addr, l10n: context.l10n);
    final bool isDuplicate =
        addr.isNotEmpty &&
        addr != widget.initialAddress &&
        widget.prefs.contacts.containsKey(addr);
    final String? addrError =
        formatError ??
        (isDuplicate ? context.l10n.addressAlreadyInContacts : null);
    final bool canSave =
        !_isSaving && addr.isNotEmpty && name.isNotEmpty && addrError == null;

    return SyriusModalShell(
      title: isEditing ? context.l10n.editContact : context.l10n.addContact,
      actions: <Widget>[
        SyriusPillButton(
          label: context.l10n.cancel,
          onPressed: _isSaving ? null : () => Navigator.of(context).pop(),
        ),
        SyriusGradientButton(
          label: context.l10n.confirm,
          height: 36,
          isLoading: _isSaving,
          onPressed: canSave ? () => unawaited(_onConfirm(addr, name)) : null,
        ),
      ],
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          TextField(
            controller: _nameCtrl,
            enabled: !_isSaving,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(hintText: context.l10n.name),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _addrCtrl,
            enabled: !_isSaving,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: context.l10n.enterNomAddress,
              errorText: addrError,
              suffixIcon: PasteContentButton(
                controller: _addrCtrl,
                onPasted: (_) => setState(() {}),
              ),
            ),
          ),
        ],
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

class _RenameWalletDialog extends StatefulWidget {
  const _RenameWalletDialog({required this.meta});

  final WalletFileMetadata meta;

  @override
  State<_RenameWalletDialog> createState() => _RenameWalletDialogState();
}

class _RenameWalletDialogState extends State<_RenameWalletDialog> {
  late final TextEditingController _nameCtrl;
  String? _errorText;
  bool _isSaving = false;
  String? _movedFilePath;
  WalletRenameMetadataSnapshot? _pendingMetadataSnapshot;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: p.basename(widget.meta.walletPath));
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  bool _isSameFile(String pathA, String pathB) {
    final bool Function(String, String)? override =
        debugWalletRenameIdenticalCheck;
    if (override != null) {
      return override(pathA, pathB);
    }
    try {
      return FileSystemEntity.identicalSync(pathA, pathB);
    } on FileSystemException {
      return false;
    }
  }

  String? _validateName(BuildContext context, String raw) {
    final String trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return context.l10n.walletNameCannotBeEmpty;
    }
    if (WalletFile.validateWalletNameSyntax(trimmed) != null) {
      return context.l10n.walletNameInvalidCharacters;
    }
    return null;
  }

  Future<void> _submit() async {
    final String trimmed = _nameCtrl.text.trim();
    final String? err = _validateName(context, trimmed);
    if (err != null || _isSaving) {
      setState(() => _errorText = err);
      return;
    }
    final String oldPath = widget.meta.walletPath;
    final String currentFilePath = _movedFilePath ?? oldPath;
    final String dir = p.dirname(oldPath);
    final String targetName = trimmed;
    final String targetPath = p.join(dir, targetName);
    if (p.normalize(targetPath) == p.normalize(oldPath) &&
        _movedFilePath == null &&
        _pendingMetadataSnapshot == null) {
      Navigator.of(context).pop(false);
      return;
    }
    final bool needsFileMove =
        p.normalize(currentFilePath) != p.normalize(targetPath);
    if (needsFileMove) {
      // Reject if a distinct file/entry already exists at targetPath (including
      // case-only renames like `main` -> `Main` on case-sensitive filesystems).
      final bool targetExists =
          FileSystemEntity.typeSync(targetPath) !=
          FileSystemEntityType.notFound;
      if (targetExists && !_isSameFile(currentFilePath, targetPath)) {
        setState(() => _errorText = context.l10n.walletNameAlreadyExists);
        return;
      }
      final Directory walletDir = Directory(dir);
      if (walletDir.existsSync()) {
        final String targetLower = targetName.toLowerCase();
        try {
          await for (final FileSystemEntity entity in walletDir.list()) {
            if (p.basename(entity.path).toLowerCase() == targetLower &&
                !_isSameFile(currentFilePath, entity.path)) {
              if (mounted) {
                setState(
                  () => _errorText = context.l10n.walletNameAlreadyExists,
                );
              }
              return;
            }
          }
        } on FileSystemException {
          // Proceed to rename if directory listing fails.
        }
      }
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _isSaving = true;
      _errorText = null;
    });
    // Capture the original metadata snapshot before moving the keystore or
    // mutating preferences, and retain it across retries until either
    // migration completes or full metadata + file rollback succeeds.
    _pendingMetadataSnapshot ??= WalletUtils.snapshotRenameMetadata(oldPath);
    final String? previousMovedPath = _movedFilePath;
    bool movedInThisAttempt = false;
    bool metadataRollbackComplete = true;
    try {
      if (needsFileMove) {
        await File(currentFilePath).rename(targetPath);
        _movedFilePath = targetPath;
        movedInThisAttempt = true;
      }
      await WalletUtils.migrateFailedUnlockAttemptsOnRename(
        oldPath,
        targetPath,
        snapshot: _pendingMetadataSnapshot,
        onRollbackCompleted: ({required bool rollbackComplete}) {
          metadataRollbackComplete = rollbackComplete;
        },
      );
      if (previousMovedPath != null &&
          p.normalize(previousMovedPath) != p.normalize(targetPath) &&
          p.normalize(previousMovedPath) != p.normalize(oldPath)) {
        try {
          await WalletUtils.clearFailedUnlockAttemptsForWallet(
            previousMovedPath,
          );
        } on Object {
          // Best-effort cleanup of intermediate target metadata.
        }
      }
      _movedFilePath = null;
      _pendingMetadataSnapshot = null;
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } on Object catch (e) {
      String errorMessage = e.toString();
      bool fileRollbackComplete = !movedInThisAttempt;
      if (movedInThisAttempt && metadataRollbackComplete) {
        // Use no-replace semantics for rollback: never overwrite a keystore
        // that appeared at currentFilePath while preference writes were
        // pending.
        final bool rollbackPathOccupied =
            FileSystemEntity.typeSync(currentFilePath, followLinks: false) !=
                FileSystemEntityType.notFound &&
            !_isSameFile(targetPath, currentFilePath);
        if (rollbackPathOccupied) {
          fileRollbackComplete = false;
          if (mounted) {
            errorMessage =
                '${context.l10n.walletNameAlreadyExists} ($errorMessage)';
          }
        } else {
          try {
            await File(targetPath).rename(currentFilePath);
            fileRollbackComplete = true;
            _movedFilePath =
                p.normalize(currentFilePath) == p.normalize(oldPath)
                ? null
                : currentFilePath;
          } on Object {
            fileRollbackComplete = false;
            // Leave _movedFilePath at targetPath so a retry resumes metadata
            // migration without failing on the missing source file.
          }
        }
      }
      if (metadataRollbackComplete &&
          fileRollbackComplete &&
          _movedFilePath == null) {
        _pendingMetadataSnapshot = null;
      }
      if (mounted) {
        setState(() {
          _isSaving = false;
          _errorText = errorMessage;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final String? validationError = _validateName(context, _nameCtrl.text);
    final bool canSave = !_isSaving && validationError == null;
    return SyriusModalShell(
      title: context.l10n.renameWallet,
      actions: <Widget>[
        SyriusPillButton(
          label: context.l10n.cancel,
          onPressed: _isSaving
              ? null
              : () => Navigator.of(context).pop(_movedFilePath != null),
        ),
        SyriusGradientButton(
          label: context.l10n.confirm,
          height: 36,
          isLoading: _isSaving,
          onPressed: canSave ? () => unawaited(_submit()) : null,
        ),
      ],
      child: TextField(
        controller: _nameCtrl,
        autofocus: true,
        enabled: !_isSaving,
        onChanged: (_) => setState(() => _errorText = null),
        onSubmitted: (_) {
          if (canSave) {
            unawaited(_submit());
          }
        },
        decoration: InputDecoration(
          hintText: context.l10n.walletName,
          errorText: _errorText ?? validationError,
        ),
      ),
    );
  }
}

/// Decodes a QR code from the PNG image at [imagePath] on a worker isolate so
/// PNG decoding and zxing scanning do not block the UI isolate.
///
/// Kept as a top-level function so the `Isolate.run` closure cannot capture a
/// widget `State` (`this`).
@visibleForTesting
Future<String?> decodeQrCodeFromPngFileInIsolate(String imagePath) {
  return Isolate.run<String?>(() => _decodeQrCodeFromPngFile(imagePath));
}

String? _decodeQrCodeFromPngFile(String imagePath) {
  final Uint8List bytes = File(imagePath).readAsBytesSync();
  final img.Image? image = img.decodePng(bytes);
  if (image == null) {
    return null;
  }
  final Int32List pixels = Int32List(image.width * image.height);
  int offset = 0;
  for (final img.Pixel pixel in image) {
    pixels[offset++] =
        (pixel.r.toInt() << 16) | (pixel.g.toInt() << 8) | pixel.b.toInt();
  }
  final LuminanceSource source = RGBLuminanceSource(
    image.width,
    image.height,
    pixels,
  );
  final BinaryBitmap bitmap = BinaryBitmap(HybridBinarizer(source));
  final Result result = QRCodeReader().decode(bitmap);
  return result.text;
}

class _ConnectWalletLinkDialog extends StatefulWidget {
  const _ConnectWalletLinkDialog({required this.pairBloc});

  final WalletConnectPairBloc pairBloc;

  @override
  State<_ConnectWalletLinkDialog> createState() =>
      _ConnectWalletLinkDialogState();
}

class _ConnectWalletLinkDialogState extends State<_ConnectWalletLinkDialog> {
  late final TextEditingController _uriController;
  final ScreenCapturer _screenCapturer = ScreenCapturer.instance;
  bool _isScanning = false;
  String? _inlineError;
  late int _initialSuccessCount;
  late String _lastObservedText;
  int _inputRevision = 0;
  int? _submittedInputRevision;

  @override
  void initState() {
    super.initState();
    _initialSuccessCount = widget.pairBloc.state.successCount;
    final String? initialUri = kLastWalletConnectUriNotifier.value;
    _uriController = TextEditingController(text: initialUri ?? '');
    _lastObservedText = _uriController.text;
    if (initialUri != null && initialUri.isNotEmpty) {
      kLastWalletConnectUriNotifier.value = null;
    }
    _uriController.addListener(_onUriTextChanged);
    kLastWalletConnectUriNotifier.addListener(_onExternalUriChanged);
  }

  void _onUriTextChanged() {
    final String currentText = _uriController.text;
    if (currentText != _lastObservedText) {
      _lastObservedText = currentText;
      _inputRevision++;
    }
    if (mounted) {
      setState(() {});
    }
  }

  void _onExternalUriChanged() {
    final String? incoming = kLastWalletConnectUriNotifier.value;
    if (incoming == null || incoming.isEmpty || !mounted) {
      return;
    }
    kLastWalletConnectUriNotifier.value = null;
    setState(() {
      _uriController.text = incoming;
      _inlineError = null;
    });
  }

  @override
  void dispose() {
    kLastWalletConnectUriNotifier.removeListener(_onExternalUriChanged);
    _uriController
      ..removeListener(_onUriTextChanged)
      ..dispose();
    super.dispose();
  }

  void _dispatchPair(String rawUri) {
    if (_submittedInputRevision != null ||
        widget.pairBloc.state.status == WalletConnectPairStatus.loading) {
      return;
    }
    _submittedInputRevision = _inputRevision;
    setState(() => _inlineError = null);
    widget.pairBloc.add(
      WalletConnectPairRequested(rawUri: rawUri, isWindows: Platform.isWindows),
    );
  }

  Future<void> _onScanScreenPressed() async {
    if (_isScanning) {
      return;
    }
    setState(() {
      _isScanning = true;
      _inlineError = null;
    });
    File? imageFile;
    bool windowMinimized = false;
    bool windowRestored = false;

    Future<void> ensureWindowVisible() async {
      if (!windowMinimized || windowRestored) {
        return;
      }
      windowRestored = true;
      try {
        await windowManager.restore();
      } on Object catch (_) {}
      try {
        await windowManager.show();
      } on Object catch (_) {}
    }

    try {
      if (Platform.isMacOS) {
        final bool allowed = await _screenCapturer.isAccessAllowed();
        if (!allowed) {
          await _screenCapturer.requestAccess();
          if (mounted) {
            setState(
              () =>
                  _inlineError = context.l10n.screenRecordingPermissionRequired,
            );
          }
          return;
        }
      }
      await windowManager.minimize();
      windowMinimized = true;

      final Directory wcDir = Directory(
        p.join(znnDefaultPaths.cache.path, walletConnectDirName),
      );
      if (!wcDir.existsSync()) {
        wcDir.createSync(recursive: true);
      }
      final String screenshotName =
          'screenshot-${DateTime.now().millisecondsSinceEpoch}.png';
      imageFile = await File(
        p.join(wcDir.absolute.path, screenshotName),
      ).create();

      final CapturedData? capturedData = await _screenCapturer.capture(
        imagePath: imageFile.absolute.path,
      );
      await ensureWindowVisible();
      if (!mounted) {
        return;
      }
      if (capturedData == null) {
        setState(() => _inlineError = context.l10n.userQrScanCanceled);
        return;
      }

      final String imagePath = imageFile.absolute.path;
      final String? decodedText = await decodeQrCodeFromPngFileInIsolate(
        imagePath,
      );
      if (!mounted) {
        return;
      }
      if (decodedText == null) {
        setState(
          () => _inlineError = context.l10n.pleaseScanValidWalletConnectQr,
        );
        return;
      }

      final String? wcUri = extractWalletConnectUri(
        decodedText,
        isWindows: Platform.isWindows,
      );
      if (wcUri == null) {
        setState(
          () => _inlineError = context.l10n.pleaseScanValidWalletConnectQr,
        );
        return;
      }
      _uriController.text = wcUri;
      _dispatchPair(wcUri);
    } on Object catch (e) {
      await ensureWindowVisible();
      if (mounted) {
        setState(() => _inlineError = e.toString());
      }
    } finally {
      await ensureWindowVisible();
      if (imageFile != null && imageFile.existsSync()) {
        try {
          imageFile.deleteSync();
        } on Object catch (_) {}
      }
      if (mounted) {
        setState(() => _isScanning = false);
      }
    }
  }

  Future<void> _onCameraScanPressed() async {
    final String? scannedUri = await Navigator.of(context).push<String>(
      MaterialPageRoute<String>(
        builder: (_) => const _SettingsCameraScannerPage(),
      ),
    );
    if (scannedUri == null || !mounted) {
      return;
    }
    setState(() {
      _uriController.text = scannedUri;
      _inlineError = null;
    });
    _dispatchPair(scannedUri);
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;

    return BlocProvider<WalletConnectPairBloc>.value(
      value: widget.pairBloc,
      child: BlocConsumer<WalletConnectPairBloc, WalletConnectPairState>(
        listenWhen:
            (WalletConnectPairState previous, WalletConnectPairState current) =>
                previous.successCount != current.successCount ||
                (current.error != null &&
                    previous.errorCount != current.errorCount),
        listener: (BuildContext context, WalletConnectPairState state) {
          if (state.successCount > _initialSuccessCount && mounted) {
            final bool matchesSubmittedInput =
                _submittedInputRevision == _inputRevision;
            _submittedInputRevision = null;
            _initialSuccessCount = state.successCount;
            if (matchesSubmittedInput) {
              _uriController.clear();
              Navigator.of(context).pop();
            }
          } else if (state.status == WalletConnectPairStatus.failure) {
            _submittedInputRevision = null;
            if (state.error != null && mounted) {
              setState(() => _inlineError = state.error.toString());
            }
          }
        },
        builder: (BuildContext context, WalletConnectPairState state) {
          final bool isPairing =
              state.status == WalletConnectPairStatus.loading;
          final bool isBusy = isPairing || _isScanning;
          final bool valid =
              extractWalletConnectUri(
                _uriController.text,
                isWindows: Platform.isWindows,
              ) !=
              null;

          return SyriusModalShell(
            title: context.l10n.connectByLink,
            actions: <Widget>[
              SyriusPillButton(
                label: context.l10n.cancel,
                onPressed: isBusy ? null : () => Navigator.of(context).pop(),
              ),
              SyriusGradientButton(
                label: context.l10n.connect,
                height: 36,
                isLoading: isPairing,
                onPressed: valid && !isBusy
                    ? () => _dispatchPair(_uriController.text)
                    : null,
              ),
            ],
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                TextField(
                  controller: _uriController,
                  autofocus: true,
                  enabled: !isBusy,
                  onChanged: (_) => setState(() => _inlineError = null),
                  onSubmitted: (_) {
                    if (valid && !isBusy) {
                      _dispatchPair(_uriController.text);
                    }
                  },
                  decoration: InputDecoration(
                    hintText: context.l10n.walletConnectUri,
                    suffixIcon: PasteContentButton(
                      controller: _uriController,
                      onPasted: (_) => setState(() => _inlineError = null),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    SyriusPillButton(
                      label: context.l10n.scanQr,
                      icon: Icons.qr_code_scanner_rounded,
                      compact: true,
                      isLoading: _isScanning,
                      onPressed: isBusy
                          ? null
                          : () => unawaited(_onScanScreenPressed()),
                    ),
                    if (Platform.isMacOS)
                      SyriusPillButton(
                        label: context.l10n.cameraQrScanner,
                        icon: Icons.camera_alt_outlined,
                        compact: true,
                        onPressed: isBusy
                            ? null
                            : () => unawaited(_onCameraScanPressed()),
                      ),
                  ],
                ),
                if (_inlineError != null) ...<Widget>[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.errorSurface,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: tokens.errorBorder),
                    ),
                    child: Text(
                      _inlineError!,
                      style: TextStyle(fontSize: 12, color: tokens.error),
                    ),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

class _SettingsCameraScannerPage extends StatefulWidget {
  const _SettingsCameraScannerPage();

  @override
  State<_SettingsCameraScannerPage> createState() =>
      _SettingsCameraScannerPageState();
}

class _SettingsCameraScannerPageState
    extends State<_SettingsCameraScannerPage> {
  final AiBarcodeScannerController _controller = AiBarcodeScannerController(
    facing: CameraFacing.front,
  );
  bool _detected = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String? _extractFromCapture(BarcodeCapture capture) {
    return extractWalletConnectUriFromBarcodes(
      capture.barcodes.map(
        (Barcode barcode) => barcode.rawValue ?? barcode.displayValue,
      ),
      isWindows: Platform.isWindows,
    );
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return AiBarcodeScanner(
      controller: _controller,
      validator: (BarcodeCapture capture) =>
          _extractFromCapture(capture) != null,
      onDetect: (BarcodeCapture capture) {
        if (_detected) {
          return;
        }
        final String? wcUri = _extractFromCapture(capture);
        if (wcUri == null) {
          return;
        }
        _detected = true;
        if (mounted && Navigator.of(context).canPop()) {
          Navigator.of(context).pop(wcUri);
        }
      },
      errorBuilder: (BuildContext errorContext, MobileScannerException error) {
        return Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Icon(Icons.videocam_off_outlined, size: 32, color: tokens.error),
              const SizedBox(height: 12),
              Text(
                '${error.errorCode}',
                style: TextStyle(fontSize: 13, color: tokens.textPrimary),
              ),
            ],
          ),
        );
      },
    );
  }
}
