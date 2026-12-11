part of '../settings_tab_child.dart';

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
