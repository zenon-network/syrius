import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:zenon_syrius_wallet_flutter/chains/chains.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/mobile/views/mobile_contacts_sheet.dart';
import 'package:zenon_syrius_wallet_flutter/model/model.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

enum _MobileActivityFilter { all, sent, received, pending }

final class _MobileActivityMeta {
  const _MobileActivityMeta({
    required this.label,
    required this.icon,
    required this.color,
    this.subtitle,
    this.tintLabel = false,
  });

  final String label;
  final IconData icon;
  final Color color;
  final String? subtitle;
  final bool tintLabel;
}

/// Mobile adaptation of the Syrius desktop Activity card (Screens 01–06).
class MobileActivityTab extends StatefulWidget {
  /// Creates a [MobileActivityTab].
  const MobileActivityTab({
    required this.network,
    required this.onRefreshRequested,
    this.onScopedRefreshRequested,
    super.key,
  });

  /// Active network context (supplies explorer URL).
  final WalletNetwork network;

  /// Invoked on pull-to-refresh.
  final Future<void> Function() onRefreshRequested;

  /// Optional address-scoped pull-to-refresh callback invoked with the
  /// currently scoped Activity address (or `null` when using the default/all
  /// addresses scope).
  final Future<void> Function(String? scopedAddress)? onScopedRefreshRequested;

  @override
  State<MobileActivityTab> createState() => _MobileActivityTabState();
}

class _MobileActivityTabState extends State<MobileActivityTab> {
  static final NumberFormat _amountFormat = NumberFormat('#,##0.########');
  static final DateFormat _detailDateFormat = DateFormat('d MMM yyyy · HH:mm');
  static const double _loadMoreScrollThresholdPx = 160;
  static const int _kAbiCacheMaxEntries = 256;

  static final String _kPlasmaAddressStr = plasmaAddress.toString();
  static final String _kStakeAddressStr = stakeAddress.toString();
  static final String _kPillarAddressStr = pillarAddress.toString();
  static final String _kSentinelAddressStr = sentinelAddress.toString();
  static final String _kTokenAddressStr = tokenAddress.toString();
  static final String _kHtlcAddressStr = htlcAddress.toString();
  static final String _kSwapAddressStr = swapAddress.toString();
  static final String _kBridgeAddressStr = bridgeAddress.toString();
  static final String _kLiquidityAddressStr = liquidityAddress.toString();
  static final String _kAcceleratorAddressStr = acceleratorAddress.toString();

  _MobileActivityFilter _filter = _MobileActivityFilter.all;
  bool _allAddresses = false;
  String? _scopedAddress;
  LatestTransactionsBloc? _scopedLatestBloc;
  PendingTransactionsBloc? _scopedPendingBloc;
  StreamSubscription<AutoReceiveTxState>? _autoReceiveSubscription;
  bool _lastWorkerRunning = false;
  int _lastWorkerNotificationSequence = 0;
  ShellNavigationController? _shellNavigation;
  final Set<String> _receivingHashes = <String>{};
  final Map<String, BlockData?> _abiCache = <String, BlockData?>{};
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
        if (next) {
          _scopedAddress = null;
          _disposeScopedBlocs();
        }
        _lastRequestedLatestData = null;
      });
    }
  }

  void _disposeScopedBlocs() {
    final LatestTransactionsBloc? latest = _scopedLatestBloc;
    final PendingTransactionsBloc? pending = _scopedPendingBloc;
    final StreamSubscription<AutoReceiveTxState>? sub =
        _autoReceiveSubscription;
    _scopedLatestBloc = null;
    _scopedPendingBloc = null;
    _autoReceiveSubscription = null;
    if (sub != null) {
      unawaited(sub.cancel());
    }
    if (latest != null) {
      unawaited(latest.close());
    }
    if (pending != null) {
      unawaited(pending.close());
    }
  }

  void _onAutoReceiveWorkerStateChanged(AutoReceiveTxState state) {
    final bool receivedEvent =
        state.notificationSequence != _lastWorkerNotificationSequence ||
        (_lastWorkerRunning && !state.isRunning);
    _lastWorkerRunning = state.isRunning;
    _lastWorkerNotificationSequence = state.notificationSequence;
    if (!receivedEvent || !mounted || _allAddresses) {
      return;
    }
    final String? scoped = _scopedAddress;
    if (scoped == null || scoped.isEmpty) {
      return;
    }
    final Address parsed = Address.parse(scoped);
    _scopedPendingBloc?.add(InfiniteListRefreshRequested(address: parsed));
    _scopedLatestBloc?.add(InfiniteListRefreshRequested(address: parsed));
  }

  void _syncScopedBlocsForCurrentScope() {
    final bool needsIsolatedScope =
        !_allAddresses &&
        _scopedAddress != null &&
        _scopedAddress!.isNotEmpty &&
        zenon != null;
    if (!needsIsolatedScope) {
      _disposeScopedBlocs();
      return;
    }
    _scopedLatestBloc ??= LatestTransactionsBloc(zenon: zenon!);
    _scopedPendingBloc ??= PendingTransactionsBloc(zenon: zenon!);
    if (_autoReceiveSubscription == null &&
        sl.isRegistered<AutoReceiveTxWorker>()) {
      final AutoReceiveTxWorker worker = sl<AutoReceiveTxWorker>();
      _lastWorkerRunning = worker.state.isRunning;
      _lastWorkerNotificationSequence = worker.state.notificationSequence;
      _autoReceiveSubscription = worker.stream.listen(
        _onAutoReceiveWorkerStateChanged,
      );
    }
  }

  LatestTransactionsBloc _effectiveLatestBloc(BuildContext context) =>
      _scopedLatestBloc ?? context.read<LatestTransactionsBloc>();

  PendingTransactionsBloc _effectivePendingBloc(BuildContext context) =>
      _scopedPendingBloc ?? context.read<PendingTransactionsBloc>();

  @override
  void dispose() {
    _shellNavigation?.dashboardAllAddressesFilter.removeListener(
      _onShellAllAddressesChanged,
    );
    unawaited(_autoReceiveSubscription?.cancel());
    _autoReceiveSubscription = null;
    _disposeScopedBlocs();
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

  String _activeSingleAddress() {
    if (_scopedAddress != null && _scopedAddress!.isNotEmpty) {
      return _scopedAddress!;
    }
    return kSelectedAddress ?? '';
  }

  Address? _latestQueryAddress() {
    if (_allAddresses) {
      return null;
    }
    final String addr = _activeSingleAddress();
    return addr.isNotEmpty ? Address.parse(addr) : null;
  }

  static BlockData? _tryDecodeAbi(Abi abi, List<int> data) {
    if (data.isEmpty) {
      return null;
    }
    try {
      return AccountBlockUtils.getDecodedBlockData(abi, data);
    } on Object {
      return null;
    }
  }

  BlockData? _tryDecodeAbiCached(AccountBlock info, String abiKey, Abi abi) {
    if (info.data.isEmpty) {
      return null;
    }
    final String cacheKey = '$abiKey:${info.hash}';
    if (_abiCache.containsKey(cacheKey)) {
      return _abiCache[cacheKey];
    }
    if (_abiCache.length >= _kAbiCacheMaxEntries && _abiCache.isNotEmpty) {
      _abiCache.remove(_abiCache.keys.first);
    }
    final BlockData? decoded = _tryDecodeAbi(abi, info.data);
    _abiCache[cacheKey] = decoded;
    return decoded;
  }

  _MobileActivityMeta _classifyActivity(
    AppLocalizations l10n,
    SyriusThemeTokens tokens, {
    required AccountBlock info,
    required bool isReceive,
    required bool isPending,
  }) {
    if (isPending) {
      return _MobileActivityMeta(
        label: l10n.pending,
        icon: Icons.arrow_downward_rounded,
        color: tokens.infoForeground,
        tintLabel: true,
      );
    }
    if (info.data.isNotEmpty && ZapMessageCodec.isZapData(info.data)) {
      return _MobileActivityMeta(
        label: l10n.zap,
        icon: Icons.bolt_rounded,
        color: tokens.znnInk,
        tintLabel: true,
      );
    }

    final String target = info.toAddress.toString();
    final String source = info.address.toString();
    final bool mayBeContract =
        target.startsWith('z1qxemdedded') || source.startsWith('z1qxemdedded');

    if (mayBeContract) {
      if (target == _kPlasmaAddressStr || source == _kPlasmaAddressStr) {
        final BlockData? decoded = _tryDecodeAbiCached(
          info,
          'plasma',
          Definitions.plasma,
        );
        final String? benAddr = decoded?.params['address']?.toString();
        final String plasmaSub = benAddr != null && benAddr.isNotEmpty
            ? '${l10n.plasma}, ${ZenonAddressUtils.getLabel(benAddr)}'
            : l10n.plasma;
        return _MobileActivityMeta(
          label: decoded?.function == 'Cancel' ? l10n.plasma : l10n.fused,
          icon: Icons.bolt_outlined,
          color: tokens.textSecondary,
          subtitle: plasmaSub,
        );
      }

      if (target == _kStakeAddressStr || source == _kStakeAddressStr) {
        if (isReceive) {
          return _MobileActivityMeta(
            label: l10n.reward,
            icon: Icons.monetization_on_outlined,
            color: tokens.znnInk,
            tintLabel: true,
            subtitle: l10n.stake,
          );
        }
        final BlockData? decoded = _tryDecodeAbiCached(
          info,
          'stake',
          Definitions.stake,
        );
        String? durationSub;
        final Object? durationRaw = decoded?.params['durationInSec'];
        final int? durationSec = durationRaw is BigInt
            ? durationRaw.toInt()
            : durationRaw is int
            ? durationRaw
            : null;
        if (durationSec != null && durationSec > 0) {
          final int months = math.max(1, (durationSec / (30 * 86400)).round());
          durationSub = l10n.monthsCount(months);
        }
        return _MobileActivityMeta(
          label: decoded?.function == 'Cancel' ? l10n.stake : l10n.staked,
          icon: Icons.monetization_on_outlined,
          color: tokens.textSecondary,
          subtitle: durationSub,
        );
      }

      if (target == _kPillarAddressStr || source == _kPillarAddressStr) {
        final BlockData? decoded = _tryDecodeAbiCached(
          info,
          'pillar',
          Definitions.pillar,
        );
        final String? pillarName = decoded?.params['name']?.toString();
        if (isReceive) {
          return _MobileActivityMeta(
            label: l10n.reward,
            icon: Icons.monetization_on_outlined,
            color: tokens.znnInk,
            tintLabel: true,
            subtitle: pillarName != null && pillarName.isNotEmpty
                ? '${l10n.delegation}, $pillarName'
                : l10n.delegation,
          );
        }
        final String label = switch (decoded?.function) {
          null || 'Delegate' => l10n.delegated,
          'Undelegate' => l10n.undelegated,
          _ => l10n.pillar,
        };
        return _MobileActivityMeta(
          label: label,
          icon: Icons.layers_outlined,
          color: tokens.textSecondary,
          subtitle: pillarName != null && pillarName.isNotEmpty
              ? pillarName
              : null,
        );
      }

      if (target == _kSentinelAddressStr || source == _kSentinelAddressStr) {
        if (isReceive) {
          return _MobileActivityMeta(
            label: l10n.reward,
            icon: Icons.monetization_on_outlined,
            color: tokens.znnInk,
            tintLabel: true,
            subtitle: l10n.sentinel,
          );
        }
        return _MobileActivityMeta(
          label: l10n.sentinel,
          icon: Icons.shield_outlined,
          color: tokens.textSecondary,
          subtitle: l10n.sentinel,
        );
      }

      if (target == _kTokenAddressStr || source == _kTokenAddressStr) {
        final BlockData? decoded = _tryDecodeAbiCached(
          info,
          'token',
          Definitions.token,
        );
        final String? tokenSymbol = decoded?.params['tokenSymbol']?.toString();
        return _MobileActivityMeta(
          label: l10n.token,
          icon: Icons.toll_outlined,
          color: tokens.textSecondary,
          subtitle: tokenSymbol != null && tokenSymbol.isNotEmpty
              ? tokenSymbol
              : l10n.token,
        );
      }

      if (target == _kHtlcAddressStr ||
          source == _kHtlcAddressStr ||
          target == _kSwapAddressStr ||
          source == _kSwapAddressStr ||
          target == _kBridgeAddressStr ||
          source == _kBridgeAddressStr ||
          target == _kLiquidityAddressStr ||
          source == _kLiquidityAddressStr) {
        return _MobileActivityMeta(
          label: l10n.swap,
          icon: Icons.swap_horiz_rounded,
          color: isReceive ? tokens.znnInk : tokens.textSecondary,
          tintLabel: isReceive,
        );
      }

      if (target == _kAcceleratorAddressStr ||
          source == _kAcceleratorAddressStr) {
        return _MobileActivityMeta(
          label: l10n.accelerator,
          icon: Icons.rocket_launch_outlined,
          color: isReceive ? tokens.znnInk : tokens.textSecondary,
          tintLabel: isReceive,
          subtitle: l10n.accelerator,
        );
      }
    }

    if (isReceive) {
      return _MobileActivityMeta(
        label: l10n.received,
        icon: Icons.arrow_downward_rounded,
        color: tokens.successForeground,
        tintLabel: true,
      );
    }
    return _MobileActivityMeta(
      label: l10n.sent,
      icon: Icons.arrow_upward_rounded,
      color: tokens.textSecondary,
    );
  }

  Future<void> _receivePendingBlock(Hash hash) async {
    final String hashKey = hash.toString();
    if (_isReceiveWorkerBusy() || !sl.isRegistered<AutoReceiveTxWorker>()) {
      return;
    }
    final String receiveLabel = context.l10n.receive;
    setState(() => _receivingHashes.add(hashKey));
    try {
      await sl<AutoReceiveTxWorker>().autoReceiveTransactionHash(hash);
      if (!mounted) {
        return;
      }
      final String selected = _activeSingleAddress();
      if (selected.isNotEmpty) {
        _effectivePendingBloc(context).add(
          InfiniteListRefreshRequested(address: Address.parse(selected)),
        );
      }
      _effectiveLatestBloc(context).add(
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
    if (!_allAddresses && _activeSingleAddress().isEmpty) {
      return;
    }
    final LatestTransactionsBloc bloc = _effectiveLatestBloc(context);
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
    final String selected = _activeSingleAddress();
    if (selected.isEmpty) {
      return;
    }
    final PendingTransactionsBloc bloc = _effectivePendingBloc(context);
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

  String _shorten(String value) => WalletUtils.shortenAddress(value);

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
    final String selected = _activeSingleAddress();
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

  void _applyAddressScope(
    BuildContext context, {
    required bool allAddresses,
    String? specificAddress,
  }) {
    final bool isCustomScoped =
        !allAddresses &&
        specificAddress != null &&
        specificAddress.isNotEmpty &&
        specificAddress != kSelectedAddress;
    setState(() {
      _allAddresses = allAddresses;
      _scopedAddress = isCustomScoped ? specificAddress : null;
      _lastRequestedLatestData = null;
      _lastRequestedPendingData = null;
      _syncScopedBlocsForCurrentScope();
    });
    if (_shellNavigation != null &&
        _shellNavigation!.dashboardAllAddressesFilter.value != allAddresses) {
      _shellNavigation!.dashboardAllAddressesFilter.value = allAddresses;
    }
    _effectiveLatestBloc(context).add(
      InfiniteListRefreshRequested(address: _latestQueryAddress()),
    );
    final String single = _activeSingleAddress();
    if (!allAddresses && single.isNotEmpty) {
      _effectivePendingBloc(context).add(
        InfiniteListRefreshRequested(address: Address.parse(single)),
      );
    }
  }

  Future<void> _openAddressScopeSheet(BuildContext context) async {
    final List<String> addresses = kDefaultAddressList
        .whereType<String>()
        .where((String a) => a.isNotEmpty)
        .toList(growable: false);
    if (addresses.length <= 1) {
      _applyAddressScope(
        context,
        allAddresses: !_allAddresses,
        specificAddress: addresses.firstOrNull,
      );
      return;
    }
    final SyriusThemeTokens tokens = context.syriusTheme;
    final String? picked = await showModalBottomSheet<String>(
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
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.65,
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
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
                  Text(
                    context.l10n.addresses,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: tokens.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 10),
                  const SyriusDivider(),
                  ListTile(
                    key: const Key('mobile_activity_scope_all_option'),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                    leading: Icon(
                      _allAddresses
                          ? Icons.check_circle_rounded
                          : Icons.radio_button_unchecked_rounded,
                      size: 18,
                      color: _allAddresses ? tokens.znnGreen : tokens.textMuted,
                    ),
                    title: Text(
                      context.l10n.allAddresses,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: tokens.textPrimary,
                      ),
                    ),
                    onTap: () => Navigator.of(sheetContext).pop('__ALL__'),
                  ),
                  const SyriusDivider(),
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: addresses.length,
                      separatorBuilder: (_, _) => const SyriusDivider(),
                      itemBuilder: (_, int index) {
                        final String addr = addresses[index];
                        final bool selected =
                            !_allAddresses && _activeSingleAddress() == addr;
                        return ListTile(
                          key: Key('mobile_activity_scope_addr_$addr'),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 4,
                          ),
                          leading: Icon(
                            selected
                                ? Icons.check_circle_rounded
                                : Icons.radio_button_unchecked_rounded,
                            size: 18,
                            color: selected
                                ? tokens.znnGreen
                                : tokens.textMuted,
                          ),
                          title: Text(
                            ZenonAddressUtils.getLabel(addr),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w500,
                              color: tokens.textPrimary,
                            ),
                          ),
                          subtitle: Text(
                            _shorten(addr),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: tokens.monoStyle(
                              fontSize: 11.5,
                              color: tokens.textMuted,
                            ),
                          ),
                          onTap: () => Navigator.of(sheetContext).pop(addr),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    if (!context.mounted || picked == null) {
      return;
    }
    if (picked == '__ALL__') {
      _applyAddressScope(context, allAddresses: true);
    } else {
      _applyAddressScope(
        context,
        allAddresses: false,
        specificAddress: picked,
      );
    }
  }

  String _resolveExplorerBaseUrl(String preferredExplorer) {
    final int chainId = getChainIdentifier();
    if (chainId == kChainIdDefaultValue && preferredExplorer.isNotEmpty) {
      return preferredExplorer;
    }
    return widget.network.explorerUrl;
  }

  Future<void> _showTransactionDetails(
    BuildContext context,
    AccountBlock txBlock, {
    required bool isPending,
    required String selectedExplorer,
  }) async {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool isReceive = BlockUtils.isReceiveBlock(txBlock.blockType);
    final AccountBlock info = (isReceive && txBlock.pairedAccountBlock != null)
        ? txBlock.pairedAccountBlock!
        : txBlock;
    final _MobileActivityMeta meta = _classifyActivity(
      context.l10n,
      tokens,
      info: info,
      isReceive: isReceive,
      isPending: isPending,
    );
    final String symbol = info.token?.symbol ?? kZnnCoin.symbol;
    final int decimals = info.token?.decimals ?? kZnnCoin.decimals;
    final String hash = info.hash.toString();
    final int tsMs = info.confirmationTimestampMs > 0
        ? info.confirmationTimestampMs
        : txBlock.confirmationTimestampMs;
    final String explorerBase = _resolveExplorerBaseUrl(selectedExplorer);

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
                const SizedBox(height: 16),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            context.l10n.transactionDetails,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: tokens.textPrimary,
                            ),
                          ),
                          if (meta.subtitle != null &&
                              meta.subtitle!.isNotEmpty)
                            Text(
                              meta.subtitle!,
                              style: TextStyle(
                                fontSize: 12,
                                color: tokens.textSecondary,
                              ),
                            ),
                        ],
                      ),
                    ),
                    SyriusStatusBadge(
                      label: isPending ? context.l10n.pending : meta.label,
                      tone: isPending
                          ? SyriusBadgeTone.info
                          : SyriusBadgeTone.success,
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                const SyriusDivider(),
                const SizedBox(height: 14),
                Text(
                  '${info.amount.addDecimals(decimals)} $symbol',
                  style: tokens.monoStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    color: tokens.textPrimary,
                  ),
                ),
                if (tsMs > 0) ...<Widget>[
                  const SizedBox(height: 6),
                  Text(
                    '${_detailDateFormat.format(
                      DateTime.fromMillisecondsSinceEpoch(tsMs),
                    )} (${formatMobileRelativeAge(context, tsMs)})',
                    key: const Key('mobile_activity_detail_timestamp'),
                    style: tokens.monoStyle(
                      fontSize: 11.5,
                      color: tokens.textMuted,
                    ),
                  ),
                ],
                const SizedBox(height: 14),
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
                                      _receivePendingBlock(txBlock.hash),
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
                        onPressed: () async {
                          await Clipboard.setData(ClipboardData(text: hash));
                          if (!sheetContext.mounted) {
                            return;
                          }
                          Navigator.of(sheetContext).pop();
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(context.l10n.copiedToClipboard),
                              ),
                            );
                          }
                        },
                      ),
                    ),
                    if (explorerBase.isNotEmpty) ...<Widget>[
                      const SizedBox(width: 8),
                      Expanded(
                        child: SyriusGradientButton(
                          label: context.l10n.viewOnExplorer,
                          icon: Icons.open_in_new_rounded,
                          height: 42,
                          expanded: true,
                          onPressed: () {
                            final String normalized = explorerBase.endsWith('/')
                                ? explorerBase.substring(
                                    0,
                                    explorerBase.length - 1,
                                  )
                                : explorerBase;
                            unawaited(
                              NavigationUtils.openUrl(
                                '$normalized/transaction/$hash',
                              ),
                            );
                          },
                        ),
                      ),
                    ],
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

  Future<void> _handleRefresh(BuildContext context) async {
    final String? scoped =
        (!_allAddresses &&
            _scopedAddress != null &&
            _scopedAddress!.isNotEmpty)
        ? _scopedAddress
        : null;
    if (scoped != null &&
        _scopedLatestBloc != null &&
        _scopedPendingBloc != null) {
      _lastRequestedLatestData = null;
      _lastRequestedPendingData = null;
      final Address parsed = Address.parse(scoped);
      _scopedLatestBloc!.add(InfiniteListRefreshRequested(address: parsed));
      _scopedPendingBloc!.add(InfiniteListRefreshRequested(address: parsed));
      await widget.onRefreshRequested();
      return;
    }
    if (widget.onScopedRefreshRequested != null) {
      await widget.onScopedRefreshRequested!(scoped);
      return;
    }
    await widget.onRefreshRequested();
    if (!mounted || !context.mounted || scoped == null) {
      return;
    }
    _lastRequestedLatestData = null;
    _lastRequestedPendingData = null;
    final Address parsed = Address.parse(scoped);
    try {
      _effectiveLatestBloc(context).add(
        InfiniteListRefreshRequested(address: parsed),
      );
    } on Object {
      // Optional in isolated widget tests.
    }
    try {
      _effectivePendingBloc(context).add(
        InfiniteListRefreshRequested(address: parsed),
      );
    } on Object {
      // Optional in isolated widget tests.
    }
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    context.watch<SelectedAddressNotifier>();

    return Selector<
      AppUiPreferencesNotifier,
      (bool, Map<String, String>, String)
    >(
      selector: (_, AppUiPreferencesNotifier prefs) =>
          (prefs.hideBalances, prefs.contacts, prefs.selectedExplorer),
      builder:
          (
            BuildContext context,
            (bool, Map<String, String>, String) uiSlice,
            _,
          ) {
            final bool hideBalances = uiSlice.$1;
            final Map<String, String> contacts = uiSlice.$2;
            final String selectedExplorer = uiSlice.$3;

            return RefreshIndicator(
              color: tokens.znnGreen,
              onRefresh: () => _handleRefresh(context),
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
                                  constraints: const BoxConstraints(
                                    maxWidth: 180,
                                  ),
                                  child: SyriusPillButton(
                                    key: const Key(
                                      'mobile_activity_address_scope_button',
                                    ),
                                    label: _addressScopeLabel(context),
                                    compact: true,
                                    trailingIcon:
                                        Icons.keyboard_arrow_down_rounded,
                                    onPressed: () => unawaited(
                                      _openAddressScopeSheet(context),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Center(
                              child: SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: SyriusSegmentedControl<
                                  _MobileActivityFilter
                                >(
                                  key: const Key(
                                    'mobile_activity_filter_control',
                                  ),
                                  compact: true,
                                  selected: _filter,
                                  onChanged: (_MobileActivityFilter next) {
                                    setState(() => _filter = next);
                                  },
                                  options:
                                      <
                                        SyriusSegmentOption<
                                          _MobileActivityFilter
                                        >
                                      >[
                                        SyriusSegmentOption<
                                          _MobileActivityFilter
                                        >(
                                          value: _MobileActivityFilter.all,
                                          label: context.l10n.all,
                                        ),
                                        SyriusSegmentOption<
                                          _MobileActivityFilter
                                        >(
                                          value: _MobileActivityFilter.received,
                                          label: context.l10n.received,
                                        ),
                                        SyriusSegmentOption<
                                          _MobileActivityFilter
                                        >(
                                          value: _MobileActivityFilter.sent,
                                          label: context.l10n.sent,
                                        ),
                                        SyriusSegmentOption<
                                          _MobileActivityFilter
                                        >(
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
                            ? _buildPendingList(
                                context,
                                tokens,
                                hideBalances: hideBalances,
                                contacts: contacts,
                                selectedExplorer: selectedExplorer,
                              )
                            : _buildLatestList(
                                context,
                                tokens,
                                hideBalances: hideBalances,
                                contacts: contacts,
                                selectedExplorer: selectedExplorer,
                              ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
    );
  }

  Widget _buildPendingList(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required bool hideBalances,
    required Map<String, String> contacts,
    required String selectedExplorer,
  }) {
    final PendingTransactionsBloc pendingBloc = _effectivePendingBloc(context);
    return BlocBuilder<
      PendingTransactionsBloc,
      InfiniteListState<AccountBlock>
    >(
      bloc: pendingBloc,
      builder: (BuildContext context, InfiniteListState<AccountBlock> state) {
        final List<AccountBlock> items = state.data ?? const <AccountBlock>[];
        if (!identical(_lastRequestedPendingData, state.data)) {
          _lastRequestedPendingData = null;
        }
        final bool hasMore = !state.hasReachedMax && items.isNotEmpty;
        final ValueListenable<bool>? loadingMore = _tryLoadingMoreListenable(
          pendingBloc,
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
                items[index],
                isPending: true,
                hideBalances: hideBalances,
                contacts: contacts,
                selectedExplorer: selectedExplorer,
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildLatestList(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required bool hideBalances,
    required Map<String, String> contacts,
    required String selectedExplorer,
  }) {
    final LatestTransactionsBloc latestBloc = _effectiveLatestBloc(context);
    return BlocBuilder<LatestTransactionsBloc, InfiniteListState<AccountBlock>>(
      bloc: latestBloc,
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
          latestBloc,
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
                filtered[index],
                isPending: false,
                hideBalances: hideBalances,
                contacts: contacts,
                selectedExplorer: selectedExplorer,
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
    AccountBlock txBlock, {
    required bool isPending,
    required bool hideBalances,
    required Map<String, String> contacts,
    required String selectedExplorer,
  }) {
    final bool isReceive =
        isPending || BlockUtils.isReceiveBlock(txBlock.blockType);
    final AccountBlock info =
        (!isPending && isReceive && txBlock.pairedAccountBlock != null)
        ? txBlock.pairedAccountBlock!
        : txBlock;
    final _MobileActivityMeta meta = _classifyActivity(
      context.l10n,
      tokens,
      info: info,
      isReceive: isReceive,
      isPending: isPending,
    );
    final String symbol = info.token?.symbol ?? kZnnCoin.symbol;
    final int decimals = info.token?.decimals ?? kZnnCoin.decimals;
    final Address counterparty = isReceive ? info.address : info.toAddress;
    final String cpString = counterparty.toString();
    final String fallbackLabel =
        contacts[cpString] ??
        kAddressLabelMap[cpString] ??
        _shorten(cpString);
    final String primarySubtitle = meta.subtitle ?? fallbackLabel;
    final int tsMs = info.confirmationTimestampMs > 0
        ? info.confirmationTimestampMs
        : txBlock.confirmationTimestampMs;
    final String timeAgo = (!isPending && tsMs > 0)
        ? formatMobileRelativeAge(context, tsMs)
        : '';
    final String subtitleText = timeAgo.isNotEmpty
        ? '$primarySubtitle · $timeAgo'
        : primarySubtitle;
    final String sign = info.amount == BigInt.zero
        ? ''
        : (isReceive ? '+ ' : '- ');
    final String formatted = _formatAmount(
      info.amount,
      decimals,
      hidden: hideBalances,
    );
    final String amountText = '$sign$formatted $symbol';

    return InkWell(
      onTap: () => unawaited(
        _showTransactionDetails(
          context,
          txBlock,
          isPending: isPending,
          selectedExplorer: selectedExplorer,
        ),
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
                    : (meta.tintLabel
                          ? tokens.successSurface
                          : tokens.surfaceElevated),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Icon(meta.icon, size: 16, color: meta.color),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    meta.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: meta.tintLabel && !isPending
                          ? tokens.znnInk
                          : tokens.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitleText,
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
                                    _receivePendingBlock(txBlock.hash),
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
