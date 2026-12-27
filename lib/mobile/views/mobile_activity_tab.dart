import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:zenon_syrius_wallet_flutter/chains/chains.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

enum _MobileActivityFilter { all, sent, received, pending }

/// Mobile adaptation of the Syrius desktop Activity card (Screens 01–06).
class MobileActivityTab extends StatefulWidget {
  /// Creates a [MobileActivityTab].
  const MobileActivityTab({
    required this.network,
    required this.onRefreshRequested,
    super.key,
  });

  /// Active network context (supplies explorer URL).
  final WalletNetwork network;

  /// Invoked on pull-to-refresh.
  final Future<void> Function() onRefreshRequested;

  @override
  State<MobileActivityTab> createState() => _MobileActivityTabState();
}

class _MobileActivityTabState extends State<MobileActivityTab> {
  static final NumberFormat _amountFormat = NumberFormat('#,##0.########');
  static const double _loadMoreScrollThresholdPx = 160;
  _MobileActivityFilter _filter = _MobileActivityFilter.all;
  bool _allAddresses = false;
  ShellNavigationController? _shellNavigation;
  final Set<String> _receivingHashes = <String>{};
  List<AccountBlock>? _lastRequestedLatestData;
  List<AccountBlock>? _lastRequestedPendingData;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    ShellNavigationController? nav;
    try {
      nav = Provider.of<ShellNavigationController>(context, listen: false);
    } on Object {
      nav = null;
    }
    if (!identical(nav, _shellNavigation)) {
      _shellNavigation?.dashboardAllAddressesFilter.removeListener(
        _onShellAllAddressesChanged,
      );
      _shellNavigation = nav;
      _shellNavigation?.dashboardAllAddressesFilter.addListener(
        _onShellAllAddressesChanged,
      );
      if (nav != null &&
          _allAddresses != nav.dashboardAllAddressesFilter.value) {
        _allAddresses = nav.dashboardAllAddressesFilter.value;
        _lastRequestedLatestData = null;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) {
            return;
          }
          try {
            context.read<LatestTransactionsBloc>().add(
              InfiniteListRefreshRequested(address: _latestQueryAddress()),
            );
          } on Object {
            // Optional in isolated widget tests without LatestTransactionsBloc.
          }
        });
      }
    }
  }

  void _onShellAllAddressesChanged() {
    final bool next =
        _shellNavigation?.dashboardAllAddressesFilter.value ?? false;
    if (mounted && next != _allAddresses) {
      setState(() {
        _allAddresses = next;
        _lastRequestedLatestData = null;
      });
    }
  }

  @override
  void dispose() {
    _shellNavigation?.dashboardAllAddressesFilter.removeListener(
      _onShellAllAddressesChanged,
    );
    super.dispose();
  }

  bool _isReceiveWorkerBusy() {
    if (_receivingHashes.isNotEmpty) {
      return true;
    }
    if (!sl.isRegistered<AutoReceiveTxWorker>()) {
      return false;
    }
    try {
      return sl<AutoReceiveTxWorker>().running;
    } on Object {
      return false;
    }
  }

  Future<void> _receivePendingBlock(BuildContext context, Hash hash) async {
    final String hashKey = hash.toString();
    if (_isReceiveWorkerBusy() || !sl.isRegistered<AutoReceiveTxWorker>()) {
      return;
    }
    final String receiveLabel = context.l10n.receive;
    setState(() => _receivingHashes.add(hashKey));
    try {
      await sl<AutoReceiveTxWorker>().autoReceiveTransactionHash(hash);
      if (!mounted || !context.mounted) {
        return;
      }
      final String? selected = kSelectedAddress;
      if (selected != null && selected.isNotEmpty) {
        context.read<PendingTransactionsBloc>().add(
          InfiniteListRefreshRequested(address: Address.parse(selected)),
        );
      }
      context.read<LatestTransactionsBloc>().add(
        InfiniteListRefreshRequested(address: _latestQueryAddress()),
      );
      final List<String> allAddresses = kDefaultAddressList
          .whereType<String>()
          .toList(growable: false);
      if (allAddresses.isNotEmpty && sl.isRegistered<MultipleBalanceBloc>()) {
        sl<MultipleBalanceBloc>().add(
          MultipleBalanceFetch(addresses: allAddresses),
        );
      }
    } on Object catch (error) {
      unawaited(NotificationUtils.sendNotificationError(error, receiveLabel));
    } finally {
      if (mounted) {
        setState(() => _receivingHashes.remove(hashKey));
      }
    }
  }

  Address? _latestQueryAddress() {
    if (_allAddresses) {
      return null;
    }
    return kSelectedAddress != null && kSelectedAddress!.isNotEmpty
        ? Address.parse(kSelectedAddress!)
        : null;
  }

  ValueListenable<bool>? _tryLoadingMoreListenable<T>(
    InfiniteListBloc<T> bloc,
  ) {
    try {
      return bloc.isLoadingMoreListenable;
    } on Object {
      return null;
    }
  }

  void _requestMoreLatest(
    BuildContext context,
    InfiniteListState<AccountBlock> state, {
    bool force = false,
  }) {
    if (state.hasReachedMax) {
      return;
    }
    if (!force && state.status == InfiniteListStatus.failure) {
      return;
    }
    if (!_allAddresses &&
        (kSelectedAddress == null || kSelectedAddress!.isEmpty)) {
      return;
    }
    final LatestTransactionsBloc bloc = context.read<LatestTransactionsBloc>();
    final ValueListenable<bool>? loadingMore = _tryLoadingMoreListenable(bloc);
    if (loadingMore?.value == true) {
      return;
    }
    if (!force && identical(_lastRequestedLatestData, state.data)) {
      return;
    }
    _lastRequestedLatestData = state.data;
    bloc.add(InfiniteListMoreRequested(address: _latestQueryAddress()));
  }

  void _requestMorePending(
    BuildContext context,
    InfiniteListState<AccountBlock> state, {
    bool force = false,
  }) {
    if (state.hasReachedMax) {
      return;
    }
    if (!force && state.status == InfiniteListStatus.failure) {
      return;
    }
    final String? selected = kSelectedAddress;
    if (selected == null || selected.isEmpty) {
      return;
    }
    final PendingTransactionsBloc bloc = context
        .read<PendingTransactionsBloc>();
    final ValueListenable<bool>? loadingMore = _tryLoadingMoreListenable(bloc);
    if (loadingMore?.value == true) {
      return;
    }
    if (!force && identical(_lastRequestedPendingData, state.data)) {
      return;
    }
    _lastRequestedPendingData = state.data;
    bloc.add(InfiniteListMoreRequested(address: Address.parse(selected)));
  }

  Widget _buildPaginationFooter(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required Key buttonKey,
    required bool hasError,
    required ValueListenable<bool>? loadingMore,
    required VoidCallback onLoadMore,
  }) {
    Widget buildBody({required bool isLoading}) {
      if (isLoading) {
        return const Padding(
          padding: EdgeInsets.symmetric(vertical: 14),
          child: Center(
            child: SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        );
      }
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Center(
          child: SyriusGhostButton(
            key: buttonKey,
            label: hasError ? context.l10n.retry : context.l10n.seeMore,
            color: hasError ? tokens.error : tokens.znnGreen,
            onPressed: onLoadMore,
          ),
        ),
      );
    }

    if (loadingMore == null) {
      return buildBody(isLoading: false);
    }
    return ValueListenableBuilder<bool>(
      valueListenable: loadingMore,
      builder: (_, bool isLoading, _) => buildBody(isLoading: isLoading),
    );
  }

  String _shorten(String value) {
    if (value.length <= 14) {
      return value;
    }
    return '${value.substring(0, 7)}…${value.substring(value.length - 5)}';
  }

  String _formatAmount(BigInt raw, int decimals, {required bool hidden}) {
    if (hidden) {
      return '••••';
    }
    final double value = double.tryParse(raw.addDecimals(decimals)) ?? 0;
    return _amountFormat.format(value);
  }

  String _addressScopeLabel(BuildContext context) {
    if (_allAddresses) {
      return context.l10n.allAddresses;
    }
    final String selected = kSelectedAddress ?? '';
    final String? customLabel = selected.isNotEmpty
        ? kAddressLabelMap[selected]
        : null;
    if (customLabel != null && customLabel.isNotEmpty) {
      return customLabel;
    }
    if (selected.isNotEmpty) {
      return _shorten(selected);
    }
    return context.l10n.addressNumber(1);
  }

  void _toggleAddressScope(BuildContext context) {
    final bool next = !_allAddresses;
    setState(() {
      _allAddresses = next;
      _lastRequestedLatestData = null;
    });
    if (_shellNavigation != null &&
        _shellNavigation!.dashboardAllAddressesFilter.value != next) {
      _shellNavigation!.dashboardAllAddressesFilter.value = next;
    }
    context.read<LatestTransactionsBloc>().add(
      InfiniteListRefreshRequested(address: _latestQueryAddress()),
    );
  }

  Future<void> _showTransactionDetails(
    BuildContext context,
    AccountBlock txBlock, {
    required bool isPending,
  }) async {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool isReceive = BlockUtils.isReceiveBlock(txBlock.blockType);
    final AccountBlock info = (isReceive && txBlock.pairedAccountBlock != null)
        ? txBlock.pairedAccountBlock!
        : txBlock;
    final String symbol = info.token?.symbol ?? kZnnCoin.symbol;
    final int decimals = info.token?.decimals ?? kZnnCoin.decimals;
    final String hash = info.hash.toString();

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: tokens.surface,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
        side: BorderSide(color: tokens.border),
      ),
      builder: (BuildContext sheetContext) {
        return SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              20,
              12,
              20,
              24 + MediaQuery.viewInsetsOf(sheetContext).bottom,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: tokens.borderStrong,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        context.l10n.transactionDetails,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: tokens.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SyriusStatusBadge(
                      label: isPending
                          ? context.l10n.pending
                          : (isReceive
                                ? context.l10n.received
                                : context.l10n.sent),
                      tone: isPending
                          ? SyriusBadgeTone.info
                          : (isReceive
                                ? SyriusBadgeTone.success
                                : SyriusBadgeTone.neutral),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                const SyriusDivider(),
                const SizedBox(height: 12),
                _buildDetailRow(
                  tokens,
                  label: context.l10n.amount,
                  value: '${info.amount.addDecimals(decimals)} $symbol',
                ),
                const SizedBox(height: 10),
                _buildDetailRow(
                  tokens,
                  label: context.l10n.from,
                  value: info.address.toString(),
                ),
                const SizedBox(height: 10),
                _buildDetailRow(
                  tokens,
                  label: context.l10n.to,
                  value: info.toAddress.toString(),
                ),
                const SizedBox(height: 10),
                _buildDetailRow(tokens, label: context.l10n.hash, value: hash),
                if (isPending &&
                    sl.isRegistered<AutoReceiveTxWorker>()) ...<Widget>[
                  const SizedBox(height: 16),
                  BlocBuilder<AutoReceiveTxWorker, AutoReceiveTxState>(
                    bloc: sl<AutoReceiveTxWorker>(),
                    builder:
                        (
                          BuildContext buttonContext,
                          AutoReceiveTxState workerState,
                        ) {
                          final bool isWorkerBusy =
                              workerState.isRunning || _isReceiveWorkerBusy();
                          return SyriusGradientButton(
                            key: const Key(
                              'mobile_activity_detail_receive_button',
                            ),
                            label: _receivingHashes.contains(hash)
                                ? buttonContext.l10n.receiving
                                : buttonContext.l10n.receive,
                            icon: Icons.arrow_downward_rounded,
                            height: 42,
                            expanded: true,
                            isLoading: _receivingHashes.contains(hash),
                            onPressed: isWorkerBusy
                                ? null
                                : () {
                                    Navigator.of(sheetContext).pop();
                                    unawaited(
                                      _receivePendingBlock(
                                        context,
                                        txBlock.hash,
                                      ),
                                    );
                                  },
                          );
                        },
                  ),
                ],
                const SizedBox(height: 18),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: SyriusPillButton(
                        label: context.l10n.hash,
                        icon: Icons.copy_rounded,
                        height: 42,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        onPressed: () {
                          unawaited(
                            Clipboard.setData(ClipboardData(text: hash)),
                          );
                          Navigator.of(sheetContext).pop();
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: SyriusGradientButton(
                        label: context.l10n.viewOnExplorer,
                        icon: Icons.open_in_new_rounded,
                        height: 42,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        expanded: true,
                        onPressed: () {
                          Navigator.of(sheetContext).pop();
                          unawaited(
                            NavigationUtils.openUrl(
                              '${widget.network.explorerUrl}/transaction/$hash',
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildDetailRow(
    SyriusThemeTokens tokens, {
    required String label,
    required String value,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(label.toUpperCase(), style: tokens.microLabelStyle()),
        const SizedBox(height: 4),
        SelectableText(
          value,
          style: tokens.monoStyle(fontSize: 12, color: tokens.textPrimary),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final AppUiPreferencesNotifier uiPrefs = context
        .watch<AppUiPreferencesNotifier>();
    context.watch<SelectedAddressNotifier>();

    return RefreshIndicator(
      color: tokens.znnGreen,
      onRefresh: widget.onRefreshRequested,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        child: SyriusCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            context.l10n.activity,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: tokens.textPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 180),
                          child: SyriusPillButton(
                            key: const Key(
                              'mobile_activity_address_scope_button',
                            ),
                            label: _addressScopeLabel(context),
                            compact: true,
                            trailingIcon: Icons.keyboard_arrow_down_rounded,
                            onPressed: () => _toggleAddressScope(context),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Center(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: SyriusSegmentedControl<_MobileActivityFilter>(
                          key: const Key('mobile_activity_filter_control'),
                          compact: true,
                          selected: _filter,
                          onChanged: (_MobileActivityFilter next) {
                            setState(() => _filter = next);
                          },
                          options: <SyriusSegmentOption<_MobileActivityFilter>>[
                            SyriusSegmentOption<_MobileActivityFilter>(
                              value: _MobileActivityFilter.all,
                              label: context.l10n.all,
                            ),
                            SyriusSegmentOption<_MobileActivityFilter>(
                              value: _MobileActivityFilter.received,
                              label: context.l10n.received,
                            ),
                            SyriusSegmentOption<_MobileActivityFilter>(
                              value: _MobileActivityFilter.sent,
                              label: context.l10n.sent,
                            ),
                            SyriusSegmentOption<_MobileActivityFilter>(
                              value: _MobileActivityFilter.pending,
                              label: context.l10n.pending,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SyriusDivider(),
              Expanded(
                child: _filter == _MobileActivityFilter.pending
                    ? _buildPendingList(context, tokens, uiPrefs)
                    : _buildLatestList(context, tokens, uiPrefs),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPendingList(
    BuildContext context,
    SyriusThemeTokens tokens,
    AppUiPreferencesNotifier uiPrefs,
  ) {
    return BlocBuilder<
      PendingTransactionsBloc,
      InfiniteListState<AccountBlock>
    >(
      builder: (BuildContext context, InfiniteListState<AccountBlock> state) {
        final List<AccountBlock> items = state.data ?? const <AccountBlock>[];
        if (!identical(_lastRequestedPendingData, state.data)) {
          _lastRequestedPendingData = null;
        }
        final bool hasMore = !state.hasReachedMax && items.isNotEmpty;
        final ValueListenable<bool>? loadingMore = _tryLoadingMoreListenable(
          context.read<PendingTransactionsBloc>(),
        );
        if (items.isEmpty) {
          return ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            children: <Widget>[
              const SizedBox(height: 64),
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(
                    context.l10n.noPendingTransactions,
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13, color: tokens.textMuted),
                  ),
                ),
              ),
            ],
          );
        }
        return NotificationListener<ScrollNotification>(
          onNotification: (ScrollNotification notification) {
            if (notification.metrics.pixels >=
                notification.metrics.maxScrollExtent -
                    _loadMoreScrollThresholdPx) {
              _requestMorePending(context, state);
            }
            return false;
          },
          child: ListView.separated(
            physics: const AlwaysScrollableScrollPhysics(),
            itemCount: items.length + (hasMore ? 1 : 0),
            separatorBuilder: (_, _) => const SyriusDivider(),
            itemBuilder: (BuildContext context, int index) {
              if (index >= items.length) {
                return _buildPaginationFooter(
                  context,
                  tokens,
                  buttonKey: const Key('mobile_pending_load_more_button'),
                  hasError: state.status == InfiniteListStatus.failure,
                  loadingMore: loadingMore,
                  onLoadMore: () =>
                      _requestMorePending(context, state, force: true),
                );
              }
              return _buildTxRow(
                context,
                tokens,
                uiPrefs,
                items[index],
                isPending: true,
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildLatestList(
    BuildContext context,
    SyriusThemeTokens tokens,
    AppUiPreferencesNotifier uiPrefs,
  ) {
    return BlocBuilder<LatestTransactionsBloc, InfiniteListState<AccountBlock>>(
      builder: (BuildContext context, InfiniteListState<AccountBlock> state) {
        final List<AccountBlock> allBlocks =
            state.data ?? const <AccountBlock>[];
        if (!identical(_lastRequestedLatestData, state.data)) {
          _lastRequestedLatestData = null;
        }
        final List<AccountBlock> filtered = allBlocks
            .where((AccountBlock block) {
              final bool isReceive = BlockUtils.isReceiveBlock(block.blockType);
              return switch (_filter) {
                _MobileActivityFilter.all => true,
                _MobileActivityFilter.received => isReceive,
                _MobileActivityFilter.sent => !isReceive,
                _MobileActivityFilter.pending => false,
              };
            })
            .toList(growable: false);

        if (state.status == InfiniteListStatus.initial && allBlocks.isEmpty) {
          return const Center(child: CircularProgressIndicator());
        }
        final bool hasMore = !state.hasReachedMax && allBlocks.isNotEmpty;
        final ValueListenable<bool>? loadingMore = _tryLoadingMoreListenable(
          context.read<LatestTransactionsBloc>(),
        );
        if (filtered.isEmpty) {
          return ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            children: <Widget>[
              const SizedBox(height: 64),
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(
                    context.l10n.noTransactionsYet,
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13, color: tokens.textMuted),
                  ),
                ),
              ),
              if (hasMore) ...<Widget>[
                const SizedBox(height: 12),
                _buildPaginationFooter(
                  context,
                  tokens,
                  buttonKey: const Key('mobile_activity_load_more_button'),
                  hasError: state.status == InfiniteListStatus.failure,
                  loadingMore: loadingMore,
                  onLoadMore: () =>
                      _requestMoreLatest(context, state, force: true),
                ),
              ],
            ],
          );
        }

        return NotificationListener<ScrollNotification>(
          onNotification: (ScrollNotification notification) {
            if (notification.metrics.pixels >=
                notification.metrics.maxScrollExtent -
                    _loadMoreScrollThresholdPx) {
              _requestMoreLatest(context, state);
            }
            return false;
          },
          child: ListView.separated(
            physics: const AlwaysScrollableScrollPhysics(),
            itemCount: filtered.length + (hasMore ? 1 : 0),
            separatorBuilder: (_, _) => const SyriusDivider(),
            itemBuilder: (BuildContext context, int index) {
              if (index >= filtered.length) {
                return _buildPaginationFooter(
                  context,
                  tokens,
                  buttonKey: const Key('mobile_activity_load_more_button'),
                  hasError: state.status == InfiniteListStatus.failure,
                  loadingMore: loadingMore,
                  onLoadMore: () =>
                      _requestMoreLatest(context, state, force: true),
                );
              }
              return _buildTxRow(
                context,
                tokens,
                uiPrefs,
                filtered[index],
                isPending: false,
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildTxRow(
    BuildContext context,
    SyriusThemeTokens tokens,
    AppUiPreferencesNotifier uiPrefs,
    AccountBlock txBlock, {
    required bool isPending,
  }) {
    final bool isReceive =
        isPending || BlockUtils.isReceiveBlock(txBlock.blockType);
    final AccountBlock info =
        (!isPending && isReceive && txBlock.pairedAccountBlock != null)
        ? txBlock.pairedAccountBlock!
        : txBlock;
    final String symbol = info.token?.symbol ?? kZnnCoin.symbol;
    final int decimals = info.token?.decimals ?? kZnnCoin.decimals;
    final Address counterparty = isReceive ? info.address : info.toAddress;
    final String cpString = counterparty.toString();
    final String label =
        uiPrefs.contactLabelFor(cpString) ??
        kAddressLabelMap[cpString] ??
        _shorten(cpString);
    final String sign = info.amount == BigInt.zero
        ? ''
        : (isReceive ? '+ ' : '- ');
    final String formatted = _formatAmount(
      info.amount,
      decimals,
      hidden: uiPrefs.hideBalances,
    );
    final String amountText = '$sign$formatted $symbol';

    return InkWell(
      onTap: () => unawaited(
        _showTransactionDetails(context, txBlock, isPending: isPending),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: <Widget>[
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: isPending
                    ? tokens.infoSurface
                    : (isReceive
                          ? tokens.successSurface
                          : tokens.surfaceElevated),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Icon(
                isReceive
                    ? Icons.arrow_downward_rounded
                    : Icons.arrow_upward_rounded,
                size: 16,
                color: isPending
                    ? tokens.infoForeground
                    : (isReceive
                          ? tokens.successForeground
                          : tokens.textSecondary),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    isPending
                        ? context.l10n.pending
                        : (isReceive
                              ? context.l10n.received
                              : context.l10n.sent),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: tokens.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: tokens.monoStyle(
                      fontSize: 11.5,
                      color: tokens.textMuted,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (isPending && sl.isRegistered<AutoReceiveTxWorker>())
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 140),
                    child: Text(
                      amountText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.right,
                      style: tokens.monoStyle(
                        fontWeight: FontWeight.w600,
                        color: tokens.znnGreen,
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  BlocBuilder<AutoReceiveTxWorker, AutoReceiveTxState>(
                    bloc: sl<AutoReceiveTxWorker>(),
                    builder:
                        (
                          BuildContext buttonContext,
                          AutoReceiveTxState workerState,
                        ) {
                          final bool isWorkerBusy =
                              workerState.isRunning || _isReceiveWorkerBusy();
                          final bool isReceivingThis = _receivingHashes
                              .contains(txBlock.hash.toString());
                          return SyriusPillButton(
                            key: Key(
                              'mobile_activity_receive_pending_${txBlock.hash}',
                            ),
                            label: isReceivingThis
                                ? buttonContext.l10n.receiving
                                : buttonContext.l10n.receive,
                            compact: true,
                            isLoading: isReceivingThis,
                            onPressed: isWorkerBusy
                                ? null
                                : () => unawaited(
                                    _receivePendingBlock(context, txBlock.hash),
                                  ),
                          );
                        },
                  ),
                ],
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 150),
                child: Text(
                  amountText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.right,
                  style: tokens.monoStyle(
                    fontWeight: FontWeight.w600,
                    color: isReceive ? tokens.znnGreen : tokens.textPrimary,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
