import 'dart:async';
import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/screens/screens.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/wallet_file.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Active sub-tab inside the unified Nodes workspace (Screens 16–18).
enum NodesSubTab {
  /// Network Pillars & delegation view.
  pillars,

  /// Network Sentinels view.
  sentinels,
}

/// Displays the unified Nodes tab defaulting to Pillars (Screens 16–17).
class PillarsTabChild extends StatelessWidget {
  /// Creates a [PillarsTabChild].
  const PillarsTabChild({
    required this._onStepperNotificationSeeMorePressed,
    super.key,
  });

  final VoidCallback _onStepperNotificationSeeMorePressed;

  @override
  Widget build(BuildContext context) {
    return NodesWorkspaceView(
      initialTab: NodesSubTab.pillars,
      onStepperNotificationSeeMorePressed: _onStepperNotificationSeeMorePressed,
    );
  }
}

/// Unified Nodes screen combining Pillars (delegation + My Pillar management)
/// and Sentinels into one clean tabbed workspace (Screens 16–18).
class NodesWorkspaceView extends StatefulWidget {
  /// Creates a [NodesWorkspaceView].
  const NodesWorkspaceView({
    required this.initialTab,
    required this.onStepperNotificationSeeMorePressed,
    super.key,
  });

  /// Initial sub-tab selected when mounted.
  final NodesSubTab initialTab;

  /// Callback passed into Pillar/Sentinel creation and update steppers.
  final VoidCallback onStepperNotificationSeeMorePressed;

  @override
  State<NodesWorkspaceView> createState() => _NodesWorkspaceViewState();
}

enum _PillarSortField { weight, apr, uptime, name }

class _NodesWorkspaceViewState extends State<NodesWorkspaceView> {
  static final NumberFormat _intFormat = NumberFormat.decimalPattern();
  static final NumberFormat _compactFormat = NumberFormat.compact();
  static final NumberFormat _amountFormat = NumberFormat('#,##0.###');

  late final PillarsBloc _pillarsBloc;
  late final SentinelsBloc _sentinelsBloc;
  late final SentinelsByOwnerBloc _sentinelsByOwnerBloc;
  late final UncollectedPillarRewardsBloc _uncollectedPillarBloc;
  late final UncollectedSentinelRewardsBloc _uncollectedSentinelBloc;
  late final DelegationBloc _delegationBloc;
  late final UndelegateBloc _undelegateBloc;
  late final SendTransactionBloc _sendTransactionBloc;
  late final CreatePillarQsrInfoBloc _pillarQsrInfoBloc;
  late final PillarDepositQsrBloc _pillarDepositQsrBloc;
  late final PillarWithdrawQsrBloc _pillarWithdrawQsrBloc;
  late final CreateSentinelQsrInfoBloc _sentinelQsrInfoBloc;
  late final SentinelDepositQsrBloc _sentinelDepositQsrBloc;
  late final SentinelWithdrawQsrBloc _sentinelWithdrawQsrBloc;
  late final RevokeSentinelBloc _revokeSentinelBloc;

  SelectedAddressNotifier? _addressNotifier;
  AppUiPreferencesNotifier? _uiPrefsNotifier;
  FiatPriceService? _fiatPriceService;
  bool _fiatPollingAcquired = false;
  String? _lastAddress;
  String? _pillarQsrFetchedForAddress;

  late NodesSubTab _activeSubTab = widget.initialTab;
  bool _showMyPillarPanel = false;
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  _PillarSortField _sortField = _PillarSortField.weight;
  String? _expandedPillarName;
  String? _pendingRegisteredPillarName;
  String? _delegatingPillarName;
  bool _collecting = false;
  String? _copiedKey;
  Timer? _copiedResetTimer;

  @override
  void initState() {
    super.initState();
    _lastAddress = kSelectedAddress;
    final Address address = Address.parse(kSelectedAddress!);
    _pillarsBloc = PillarsBloc(zenon: zenon!)
      ..add(const InfiniteListRequested());
    _sentinelsBloc = SentinelsBloc(zenon: zenon!)
      ..add(const InfiniteListRequested());
    _sentinelsByOwnerBloc = SentinelsByOwnerBloc(zenon: zenon!)
      ..add(FetchRequestData(address: address));
    _uncollectedPillarBloc = UncollectedPillarRewardsBloc(zenon: zenon!)
      ..add(FetchRequestData(address: address));
    _uncollectedSentinelBloc = UncollectedSentinelRewardsBloc(zenon: zenon!)
      ..add(FetchRequestData(address: address));
    _delegationBloc = DelegationBloc(
      accountBlockUtils: AccountBlockUtils(),
      zenon: zenon!,
    );
    _undelegateBloc = UndelegateBloc(
      accountBlockUtils: AccountBlockUtils(),
      zenon: zenon!,
    );
    _sendTransactionBloc = SendTransactionBloc();
    _pillarQsrInfoBloc = CreatePillarQsrInfoBloc(zenon: zenon!);
    _pillarDepositQsrBloc = PillarDepositQsrBloc(
      accountBlockUtils: AccountBlockUtils(),
      zenon: zenon!,
      zenonAddressUtils: ZenonAddressUtils(),
    );
    _pillarWithdrawQsrBloc = PillarWithdrawQsrBloc(
      accountBlockUtils: AccountBlockUtils(),
      zenon: zenon!,
      zenonAddressUtils: ZenonAddressUtils(),
    );
    _sentinelQsrInfoBloc = CreateSentinelQsrInfoBloc(zenon: zenon!);
    _sentinelDepositQsrBloc = SentinelDepositQsrBloc(
      accountBlockUtils: AccountBlockUtils(),
      zenon: zenon!,
      zenonAddressUtils: ZenonAddressUtils(),
    );
    _sentinelWithdrawQsrBloc = SentinelWithdrawQsrBloc(
      accountBlockUtils: AccountBlockUtils(),
      zenon: zenon!,
      zenonAddressUtils: ZenonAddressUtils(),
    );
    _revokeSentinelBloc = RevokeSentinelBloc(
      accountBlockUtils: AccountBlockUtils(),
      zenon: zenon!,
      zenonAddressUtils: ZenonAddressUtils(),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    SelectedAddressNotifier? notifier;
    try {
      notifier = Provider.of<SelectedAddressNotifier>(context, listen: false);
    } on ProviderNotFoundException {
      notifier = null;
    }
    if (notifier != _addressNotifier) {
      _addressNotifier?.removeListener(_onSelectedAddressChanged);
      _addressNotifier = notifier;
      _addressNotifier?.addListener(_onSelectedAddressChanged);
    }

    AppUiPreferencesNotifier? uiPrefs;
    try {
      uiPrefs = Provider.of<AppUiPreferencesNotifier>(context, listen: false);
    } on ProviderNotFoundException {
      uiPrefs = null;
    }
    if (uiPrefs != _uiPrefsNotifier) {
      _uiPrefsNotifier?.removeListener(_syncFiatPolling);
      _uiPrefsNotifier = uiPrefs;
      _uiPrefsNotifier?.addListener(_syncFiatPolling);
    }

    FiatPriceService? fiatService;
    try {
      fiatService = Provider.of<FiatPriceService>(context, listen: false);
    } on ProviderNotFoundException {
      fiatService = null;
    }
    if (fiatService != _fiatPriceService) {
      _releaseFiatPolling();
      _fiatPriceService = fiatService;
    }
    _syncFiatPolling();
  }

  void _syncFiatPolling() {
    final bool shouldPoll =
        _fiatPriceService != null &&
        (_uiPrefsNotifier?.showFiatValues ?? false);
    if (shouldPoll && !_fiatPollingAcquired) {
      _fiatPriceService!.acquirePolling();
      _fiatPollingAcquired = true;
    } else if (!shouldPoll && _fiatPollingAcquired) {
      _releaseFiatPolling();
    }
  }

  void _releaseFiatPolling() {
    if (_fiatPollingAcquired) {
      _fiatPriceService?.releasePolling();
      _fiatPollingAcquired = false;
    }
  }

  FiatPriceService? _watchFiatService(BuildContext context) {
    try {
      return context.watch<FiatPriceService>();
    } on ProviderNotFoundException {
      return null;
    }
  }

  void _onSelectedAddressChanged() {
    final String? nextAddress = kSelectedAddress;
    if (!mounted ||
        nextAddress == null ||
        nextAddress.isEmpty ||
        nextAddress == _lastAddress) {
      return;
    }
    _lastAddress = nextAddress;
    _pillarQsrFetchedForAddress = null;
    final Address address = Address.parse(nextAddress);
    _sentinelsByOwnerBloc.add(FetchRequestData(address: address));
    _uncollectedPillarBloc.add(FetchRequestData(address: address));
    _uncollectedSentinelBloc.add(FetchRequestData(address: address));
    _tryRefreshAncestorBlocs(address);
    setState(() {
      _showMyPillarPanel = false;
      _expandedPillarName = null;
      _pendingRegisteredPillarName = null;
    });
  }

  void _tryRefreshAncestorBlocs(Address address) {
    try {
      context.read<PillarsByOwnerBloc>().add(
        FetchRequestData(address: address),
      );
    } on ProviderNotFoundException {
      // Optional ancestor in isolated widget tests.
    }
    try {
      context.read<DelegationStatsBloc>().add(
        FetchRequestData(address: address),
      );
    } on ProviderNotFoundException {
      // Optional ancestor in isolated widget tests.
    }
    try {
      context.read<PillarRewardsHistoryBloc>().add(
        FetchRequestData(address: address),
      );
    } on ProviderNotFoundException {
      // Optional ancestor in isolated widget tests.
    }
    try {
      context.read<SentinelRewardsHistoryBloc>().add(
        FetchRequestData(address: address),
      );
    } on ProviderNotFoundException {
      // Optional ancestor in isolated widget tests.
    }
  }

  void _ensurePillarQsrInfoLoaded() {
    final String? selected = kSelectedAddress;
    if (selected == null ||
        selected.isEmpty ||
        _pillarQsrFetchedForAddress == selected) {
      return;
    }
    _pillarQsrFetchedForAddress = selected;
    _pillarQsrInfoBloc.add(FetchRequestData(address: Address.parse(selected)));
  }

  void _copyWithFeedback(String key, String text) {
    unawaited(Clipboard.setData(ClipboardData(text: text)));
    _copiedResetTimer?.cancel();
    setState(() => _copiedKey = key);
    _copiedResetTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) {
        setState(() => _copiedKey = null);
      }
    });
  }

  @override
  void dispose() {
    _copiedResetTimer?.cancel();
    _addressNotifier?.removeListener(_onSelectedAddressChanged);
    _uiPrefsNotifier?.removeListener(_syncFiatPolling);
    _releaseFiatPolling();
    _searchController.dispose();
    _searchFocusNode.dispose();
    unawaited(_pillarsBloc.close());
    unawaited(_sentinelsBloc.close());
    unawaited(_sentinelsByOwnerBloc.close());
    unawaited(_uncollectedPillarBloc.close());
    unawaited(_uncollectedSentinelBloc.close());
    unawaited(_delegationBloc.close());
    unawaited(_undelegateBloc.close());
    unawaited(_sendTransactionBloc.close());
    unawaited(_pillarQsrInfoBloc.close());
    unawaited(_pillarDepositQsrBloc.close());
    unawaited(_pillarWithdrawQsrBloc.close());
    unawaited(_sentinelQsrInfoBloc.close());
    unawaited(_sentinelDepositQsrBloc.close());
    unawaited(_sentinelWithdrawQsrBloc.close());
    unawaited(_revokeSentinelBloc.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MultiBlocProvider(
      providers: <SingleChildWidget>[
        BlocProvider<PillarsBloc>.value(value: _pillarsBloc),
        BlocProvider<SentinelsBloc>.value(value: _sentinelsBloc),
        BlocProvider<SentinelsByOwnerBloc>.value(value: _sentinelsByOwnerBloc),
        BlocProvider<UncollectedPillarRewardsBloc>.value(
          value: _uncollectedPillarBloc,
        ),
        BlocProvider<UncollectedSentinelRewardsBloc>.value(
          value: _uncollectedSentinelBloc,
        ),
        BlocProvider<DelegationBloc>.value(value: _delegationBloc),
        BlocProvider<UndelegateBloc>.value(value: _undelegateBloc),
        BlocProvider<SendTransactionBloc>.value(value: _sendTransactionBloc),
        BlocProvider<CreatePillarQsrInfoBloc>.value(value: _pillarQsrInfoBloc),
        BlocProvider<PillarDepositQsrBloc>.value(value: _pillarDepositQsrBloc),
        BlocProvider<PillarWithdrawQsrBloc>.value(
          value: _pillarWithdrawQsrBloc,
        ),
        BlocProvider<CreateSentinelQsrInfoBloc>.value(
          value: _sentinelQsrInfoBloc,
        ),
        BlocProvider<SentinelDepositQsrBloc>.value(
          value: _sentinelDepositQsrBloc,
        ),
        BlocProvider<SentinelWithdrawQsrBloc>.value(
          value: _sentinelWithdrawQsrBloc,
        ),
        BlocProvider<RevokeSentinelBloc>.value(value: _revokeSentinelBloc),
      ],
      child: Builder(builder: _buildBody),
    );
  }

  Widget _buildBody(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final AppUiPreferencesNotifier uiPrefs = context
        .watch<AppUiPreferencesNotifier>();
    final FiatPriceService? fiatService = _watchFiatService(context);

    final bool pillarModeAllowsPanel =
        uiPrefs.pillarMode != FeatureDisplayMode.off;

    return MultiBlocListener(
      listeners: <SingleChildWidget>[
        BlocListener<PillarsByOwnerBloc, FetchState<List<PillarInfo>>>(
          listener: (BuildContext context, FetchState<List<PillarInfo>> state) {
            final String? pending = _pendingRegisteredPillarName;
            if (pending != null &&
                state is FetchPopulated<List<PillarInfo>> &&
                state.data.any((PillarInfo p) => p.name == pending)) {
              setState(() {
                _pendingRegisteredPillarName = null;
                _expandedPillarName = pending;
              });
            }
          },
        ),
        BlocListener<DelegationBloc, DelegationState>(
          listener: (BuildContext context, DelegationState state) {
            if (state is DelegationDone) {
              setState(() => _delegatingPillarName = null);
              context.read<DelegationStatsBloc>().add(
                FetchRequestData(address: Address.parse(kSelectedAddress!)),
              );
            } else if (state is DelegationFailure) {
              setState(() => _delegatingPillarName = null);
              unawaited(
                NotificationUtils.sendNotificationError(
                  state.exception,
                  context.l10n.pillarDelegationError,
                ),
              );
            }
          },
        ),
        BlocListener<UndelegateBloc, UndelegateState>(
          listener: (BuildContext context, UndelegateState state) {
            if (state is UndelegateDone) {
              context.read<DelegationStatsBloc>().add(
                FetchRequestData(address: Address.parse(kSelectedAddress!)),
              );
            } else if (state is UndelegateFailure) {
              unawaited(
                NotificationUtils.sendNotificationError(
                  state.exception,
                  context.l10n.pillarDelegationError,
                ),
              );
            }
          },
        ),
        BlocListener<SendTransactionBloc, SendTransactionState>(
          listener: (BuildContext context, SendTransactionState state) {
            if (state.status == SendTransactionStatus.success) {
              setState(() => _collecting = false);
              final Address addr = Address.parse(kSelectedAddress!);
              _uncollectedPillarBloc.add(FetchRequestData(address: addr));
              _uncollectedSentinelBloc.add(FetchRequestData(address: addr));
            } else if (state.status == SendTransactionStatus.failure) {
              setState(() => _collecting = false);
            }
          },
        ),
        BlocListener<PillarDepositQsrBloc, PillarDepositQsrState>(
          listener: (BuildContext context, PillarDepositQsrState state) {
            if (state is PillarDepositQsrDone) {
              final String? addr = kSelectedAddress;
              if (addr != null) {
                _pillarQsrInfoBloc.add(
                  FetchRequestData(address: Address.parse(addr)),
                );
              }
            } else if (state is PillarDepositQsrFailure) {
              unawaited(
                NotificationUtils.sendNotificationError(
                  state.exception,
                  context.l10n.errorWhileDepositing(kQsrCoin.symbol),
                ),
              );
            }
          },
        ),
        BlocListener<PillarWithdrawQsrBloc, PillarWithdrawQsrState>(
          listener: (BuildContext context, PillarWithdrawQsrState state) {
            if (state is PillarWithdrawQsrPopulated) {
              final String? addr = kSelectedAddress;
              if (addr != null) {
                _pillarQsrInfoBloc.add(
                  FetchRequestData(address: Address.parse(addr)),
                );
              }
            } else if (state is PillarWithdrawQsrFailure) {
              unawaited(
                NotificationUtils.sendNotificationError(
                  state.exception,
                  context.l10n.errorWhileWithdrawing(kQsrCoin.symbol),
                ),
              );
            }
          },
        ),
        BlocListener<SentinelDepositQsrBloc, SentinelDepositQsrState>(
          listener: (BuildContext context, SentinelDepositQsrState state) {
            if (state is SentinelDepositQsrDone) {
              final String? addr = kSelectedAddress;
              if (addr != null) {
                _sentinelQsrInfoBloc.add(
                  FetchRequestData(address: Address.parse(addr)),
                );
              }
            } else if (state is SentinelDepositQsrFailure) {
              unawaited(
                NotificationUtils.sendNotificationError(
                  state.exception,
                  context.l10n.errorWhileDepositing(kQsrCoin.symbol),
                ),
              );
            }
          },
        ),
        BlocListener<SentinelWithdrawQsrBloc, SentinelWithdrawQsrState>(
          listener: (BuildContext context, SentinelWithdrawQsrState state) {
            if (state is SentinelWithdrawQsrPopulated) {
              final String? addr = kSelectedAddress;
              if (addr != null) {
                _sentinelQsrInfoBloc.add(
                  FetchRequestData(address: Address.parse(addr)),
                );
              }
            } else if (state is SentinelWithdrawQsrFailure) {
              unawaited(
                NotificationUtils.sendNotificationError(
                  state.exception,
                  context.l10n.errorWhileWithdrawing(kQsrCoin.symbol),
                ),
              );
            }
          },
        ),
        BlocListener<RevokeSentinelBloc, RevokeSentinelState>(
          listener: (BuildContext context, RevokeSentinelState state) {
            if (state is RevokeSentinelDone) {
              final String? addr = kSelectedAddress;
              if (addr != null) {
                _sentinelsByOwnerBloc.add(
                  FetchRequestData(address: Address.parse(addr)),
                );
              }
              _sentinelsBloc.add(const InfiniteListRefreshRequested());
              if (sl.isRegistered<MultipleBalanceBloc>()) {
                sl<MultipleBalanceBloc>().add(
                  MultipleBalanceFetch(
                    addresses: kDefaultAddressList.whereType<String>().toList(),
                  ),
                );
              }
            } else if (state is RevokeSentinelFailure) {
              unawaited(
                NotificationUtils.sendNotificationError(
                  state.exception,
                  context.l10n.errorDisassemblingSentinel,
                ),
              );
            }
          },
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (_activeSubTab == NodesSubTab.pillars)
            _buildPillarTopBar(context, tokens, uiPrefs, fiatService)
          else
            _buildSentinelTopBar(context, tokens, uiPrefs, fiatService),
          if (_activeSubTab == NodesSubTab.pillars)
            AnimatedSize(
              duration: const Duration(milliseconds: 320),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 280),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (Widget child, Animation<double> animation) {
                  return FadeTransition(
                    opacity: animation,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0, 0.05),
                        end: Offset.zero,
                      ).animate(animation),
                      child: child,
                    ),
                  );
                },
                child: _showMyPillarPanel && pillarModeAllowsPanel
                    ? KeyedSubtree(
                        key: const ValueKey<String>('my_pillar_panel_open'),
                        child: _buildOwnedPillarSection(
                          context,
                          tokens,
                          uiPrefs,
                          fiatService,
                        ),
                      )
                    : const SizedBox.shrink(
                        key: ValueKey<String>('my_pillar_panel_closed'),
                      ),
              ),
            ),
          const SizedBox(height: 12),
          Expanded(child: _buildTableCard(context, tokens, uiPrefs)),
        ],
      ),
    );
  }

  Widget _buildPillarTopBar(
    BuildContext context,
    SyriusThemeTokens tokens,
    AppUiPreferencesNotifier uiPrefs,
    FiatPriceService? fiatService,
  ) {
    final FetchState<DelegationInfo> delState = context
        .watch<DelegationStatsBloc>()
        .state;
    final DelegationInfo? delInfo = delState is FetchPopulated<DelegationInfo>
        ? delState.data
        : null;

    final FetchState<List<PillarInfo>> ownedState = context
        .watch<PillarsByOwnerBloc>()
        .state;
    final PillarInfo? ownedPillar = _selectedOwnedPillar(ownedState);

    final FetchState<UncollectedReward> uncollectedState = context
        .watch<UncollectedPillarRewardsBloc>()
        .state;

    final FeatureDisplayMode pillarMode = uiPrefs.pillarMode;
    final bool allowPillarOperator = pillarMode != FeatureDisplayMode.off;

    if (allowPillarOperator &&
        _showMyPillarPanel &&
        ownedPillar == null &&
        _pendingRegisteredPillarName != null) {
      final PillarsByOwnerBloc ownerBloc = context.read<PillarsByOwnerBloc>();
      return ValueListenableBuilder<bool>(
        valueListenable: ownerBloc.isLoadingListenable,
        builder: (BuildContext context, bool isFetchingOwner, _) {
          final bool isLoadingOwner =
              isFetchingOwner || ownedState is FetchInitial<List<PillarInfo>>;
          return SyriusCard(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            child: Row(
              children: <Widget>[
                const SyriusHoverLottie(
                  assetPath: 'assets/lottie/ic_anim_pillar.json',
                  width: 48,
                  height: 48,
                  fallbackIcon: Icons.dns_outlined,
                ),
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      context.l10n.yourPillar.toUpperCase(),
                      style: tokens.microLabelStyle(),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: <Widget>[
                        Text(
                          _pendingRegisteredPillarName!,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: tokens.textPrimary,
                          ),
                        ),
                        const SizedBox(width: 10),
                        SyriusStatusBadge(
                          label: context.l10n.waiting,
                          tone: SyriusBadgeTone.info,
                          leadingDot: true,
                        ),
                      ],
                    ),
                  ],
                ),
                const Spacer(),
                SyriusPillButton(
                  label: context.l10n.refresh,
                  icon: Icons.refresh_rounded,
                  height: 36,
                  isLoading: isLoadingOwner,
                  onPressed: isLoadingOwner
                      ? null
                      : () => _refreshPendingPillar(context),
                ),
                const SizedBox(width: 8),
                SyriusPillButton(
                  label: context.l10n.close,
                  icon: Icons.close_rounded,
                  height: 36,
                  onPressed: () => setState(() {
                    _showMyPillarPanel = false;
                    _pendingRegisteredPillarName = null;
                  }),
                ),
              ],
            ),
          );
        },
      );
    }

    if (allowPillarOperator && _showMyPillarPanel && ownedPillar != null) {
      final bool isProducing = _isPillarProducing(ownedPillar);
      return SyriusCard(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        child: Row(
          children: <Widget>[
            const SyriusHoverLottie(
              assetPath: 'assets/lottie/ic_anim_pillar.json',
              width: 48,
              height: 48,
              fallbackIcon: Icons.dns_outlined,
            ),
            const SizedBox(width: 12),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  context.l10n.yourPillar.toUpperCase(),
                  style: tokens.microLabelStyle(),
                ),
                const SizedBox(height: 4),
                Row(
                  children: <Widget>[
                    Text(
                      ownedPillar.name,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: tokens.textPrimary,
                      ),
                    ),
                    const SizedBox(width: 10),
                    SyriusStatusBadge(
                      label: isProducing
                          ? context.l10n.producing
                          : context.l10n.idle,
                      tone: isProducing
                          ? SyriusBadgeTone.success
                          : SyriusBadgeTone.warning,
                      leadingDot: true,
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(width: 28),
            ..._buildUncollectedRewardsControls(
              context,
              tokens,
              uiPrefs,
              fiatService: fiatService,
              rewardState: uncollectedState,
              includeQsr: false,
              onCollect: () => _collectPillarRewards(context),
              onRetry: () => _retryPillarRewards(context),
            ),
            const Spacer(),
            SyriusPillButton(
              label: context.l10n.close,
              icon: Icons.close_rounded,
              height: 36,
              onPressed: () => setState(() {
                _showMyPillarPanel = false;
                _pendingRegisteredPillarName = null;
              }),
            ),
          ],
        ),
      );
    }

    final MultipleBalanceState balState = context
        .watch<MultipleBalanceBloc>()
        .state;
    final BigInt weightZnn =
        balState.data?[kSelectedAddress]?.znn() ?? BigInt.zero;
    final String? weightUsd =
        uiPrefs.showFiatValues && fiatService != null && weightZnn > BigInt.zero
        ? fiatService.formatTokenUsd(
            tokenStandard: kZnnCoin.tokenStandard,
            rawAmount: weightZnn,
            decimals: kZnnCoin.decimals,
            approximate: true,
            hidden: uiPrefs.hideBalances,
          )
        : null;

    final String formattedWeightZnn = uiPrefs.hideBalances
        ? '••••'
        : _formatRaw(weightZnn, kZnnCoin.decimals);
    final bool leadWithOwnedPillar =
        (pillarMode == FeatureDisplayMode.auto && ownedPillar != null) ||
        pillarMode == FeatureDisplayMode.on;

    return SyriusCard(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      child: Row(
        children: <Widget>[
          if (leadWithOwnedPillar) ...<Widget>[
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: ownedPillar != null
                  ? () {
                      _ensurePillarQsrInfoLoaded();
                      setState(() {
                        _pendingRegisteredPillarName = null;
                        _showMyPillarPanel = true;
                      });
                    }
                  : () => unawaited(_openSpawnPillar(context)),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    const SyriusHoverLottie(
                      assetPath: 'assets/lottie/ic_anim_pillar.json',
                      width: 48,
                      height: 48,
                      fallbackIcon: Icons.dns_outlined,
                    ),
                    const SizedBox(width: 10),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          context.l10n.yourPillar.toUpperCase(),
                          style: tokens.microLabelStyle(),
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: <Widget>[
                            Text(
                              ownedPillar?.name ?? context.l10n.noneYet,
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                                color: ownedPillar != null
                                    ? tokens.textPrimary
                                    : tokens.textMuted,
                              ),
                            ),
                            if (ownedPillar != null) ...<Widget>[
                              const SizedBox(width: 8),
                              SyriusStatusBadge(
                                label: _isPillarProducing(ownedPillar)
                                    ? context.l10n.producing
                                    : context.l10n.idle,
                                tone: _isPillarProducing(ownedPillar)
                                    ? SyriusBadgeTone.success
                                    : SyriusBadgeTone.warning,
                                leadingDot: true,
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            if (ownedPillar == null) ...<Widget>[
              const SizedBox(width: 14),
              SyriusPillButton(
                label: context.l10n.spawnPillar,
                icon: Icons.add_rounded,
                compact: true,
                onPressed: () => unawaited(_openSpawnPillar(context)),
              ),
            ],
            const SizedBox(width: 24),
          ] else ...<Widget>[
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  context.l10n.delegatedTo.toUpperCase(),
                  style: tokens.microLabelStyle(),
                ),
                const SizedBox(height: 5),
                Row(
                  children: <Widget>[
                    Text(
                      delInfo?.name ?? context.l10n.noneYet,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: delInfo != null
                            ? tokens.textPrimary
                            : tokens.textMuted,
                      ),
                    ),
                    if (delInfo != null) ...<Widget>[
                      const SizedBox(width: 8),
                      Text(
                        '· $formattedWeightZnn ${kZnnCoin.symbol} '
                        '${context.l10n.weight.toLowerCase()}',
                        style: tokens.monoStyle(
                          fontSize: 12.5,
                          color: tokens.textSecondary,
                        ),
                      ),
                      if (weightUsd != null) ...<Widget>[
                        const SizedBox(width: 6),
                        Text(
                          weightUsd,
                          style: tokens.monoStyle(
                            fontSize: 12,
                            color: tokens.textMuted,
                          ),
                        ),
                      ],
                    ],
                  ],
                ),
              ],
            ),
            if (delInfo != null) ...<Widget>[
              const SizedBox(width: 14),
              _buildChangeDelegationButton(context, tokens, delInfo.name),
            ],
            const SizedBox(width: 28),
          ],
          ..._buildUncollectedRewardsControls(
            context,
            tokens,
            uiPrefs,
            fiatService: fiatService,
            rewardState: uncollectedState,
            includeQsr: false,
            onCollect: () => _collectPillarRewards(context),
            onRetry: () => _retryPillarRewards(context),
          ),
          const Spacer(),
          if (leadWithOwnedPillar && delInfo != null) ...<Widget>[
            _buildChangeDelegationButton(context, tokens, delInfo.name),
            const SizedBox(width: 10),
          ],
          SyriusGhostButton(
            label: context.l10n.rewards,
            icon: Icons.bar_chart_rounded,
            onPressed: () => _showRewardsModal(context, isSentinel: false),
          ),
          if (allowPillarOperator) ...<Widget>[
            const SizedBox(width: 4),
            PopupMenuButton<String>(
              color: tokens.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
                side: BorderSide(color: tokens.border),
              ),
              icon: Icon(Icons.more_horiz, color: tokens.textSecondary),
              onSelected: (String value) {
                if (value == 'spawn') {
                  unawaited(_openSpawnPillar(context));
                } else if (value == 'mine' && ownedPillar != null) {
                  _ensurePillarQsrInfoLoaded();
                  setState(() {
                    _pendingRegisteredPillarName = null;
                    _showMyPillarPanel = true;
                  });
                }
              },
              itemBuilder: (_) => <PopupMenuEntry<String>>[
                if (ownedPillar != null)
                  PopupMenuItem<String>(
                    value: 'mine',
                    child: Text(
                      context.l10n.yourPillar,
                      style: TextStyle(color: tokens.textPrimary),
                    ),
                  ),
                PopupMenuItem<String>(
                  value: 'spawn',
                  child: Text(
                    context.l10n.spawnPillar,
                    style: TextStyle(color: tokens.textPrimary),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildChangeDelegationButton(
    BuildContext context,
    SyriusThemeTokens tokens,
    String delegatedPillarName,
  ) {
    return PopupMenuButton<String>(
      color: tokens.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: tokens.border),
      ),
      tooltip: context.l10n.change,
      onSelected: (String value) {
        if (value == 'switch') {
          _searchFocusNode.requestFocus();
        } else if (value == 'undelegate') {
          unawaited(_confirmAndUndelegate(context, delegatedPillarName));
        }
      },
      itemBuilder: (_) => <PopupMenuEntry<String>>[
        PopupMenuItem<String>(
          value: 'switch',
          child: Text(
            context.l10n.switchPillar,
            style: TextStyle(color: tokens.textPrimary),
          ),
        ),
        PopupMenuItem<String>(
          value: 'undelegate',
          child: Text(
            context.l10n.undelegate,
            style: TextStyle(color: tokens.error),
          ),
        ),
      ],
      child: IgnorePointer(
        child: SyriusPillButton(
          label: context.l10n.change,
          compact: true,
          onPressed: () {},
        ),
      ),
    );
  }

  Future<void> _confirmAndUndelegate(
    BuildContext context,
    String pillarName,
  ) async {
    final bool? confirmed = await showSyriusBlurredDialog<bool>(
      context: context,
      maxWidth: 420,
      builder: (BuildContext dialogContext) {
        final SyriusThemeTokens tokens = dialogContext.syriusTheme;
        return SyriusModalShell(
          title: dialogContext.l10n.undelegate,
          actions: <Widget>[
            SyriusPillButton(
              label: dialogContext.l10n.cancel,
              onPressed: () => Navigator.of(dialogContext).pop(false),
            ),
            SyriusPillButton(
              label: dialogContext.l10n.undelegate,
              destructive: true,
              onPressed: () => Navigator.of(dialogContext).pop(true),
            ),
          ],
          child: Text(
            dialogContext.l10n.stopDelegatingToPillar(pillarName),
            style: TextStyle(
              fontSize: 13.5,
              color: tokens.textSecondary,
              height: 1.45,
            ),
          ),
        );
      },
    );
    if ((confirmed ?? false) && mounted) {
      _undelegateBloc.add(
        UndelegateRequested(address: Address.parse(kSelectedAddress!)),
      );
    }
  }

  bool _isPillarProducing(PillarInfo p) =>
      p.producedMomentums > 0 || p.expectedMomentums == 0;

  PillarInfo? _selectedOwnedPillar(FetchState<List<PillarInfo>> ownedState) {
    if (ownedState is! FetchPopulated<List<PillarInfo>> ||
        ownedState.data.isEmpty) {
      return null;
    }
    if (_pendingRegisteredPillarName != null) {
      for (final PillarInfo item in ownedState.data) {
        if (item.name == _pendingRegisteredPillarName) {
          return item;
        }
      }
      return null;
    }
    return ownedState.data.firstWhere(
      (PillarInfo item) => item.name == _expandedPillarName,
      orElse: () => ownedState.data.first,
    );
  }

  Widget _buildOwnedPillarSection(
    BuildContext context,
    SyriusThemeTokens tokens,
    AppUiPreferencesNotifier uiPrefs,
    FiatPriceService? fiatService,
  ) {
    final FetchState<List<PillarInfo>> ownedState = context
        .watch<PillarsByOwnerBloc>()
        .state;
    final PillarInfo? p = _selectedOwnedPillar(ownedState);
    if (p == null) {
      if (_pendingRegisteredPillarName == null) {
        return const SizedBox.shrink();
      }
      final PillarsByOwnerBloc ownerBloc = context.read<PillarsByOwnerBloc>();
      final bool isOwnerError = ownedState is FetchFailure<List<PillarInfo>>;
      final String statusText = isOwnerError
          ? context.l10n.somethingWentWrong
          : context.l10n.waitingForDataFetching;
      return ValueListenableBuilder<bool>(
        valueListenable: ownerBloc.isLoadingListenable,
        builder: (BuildContext context, bool isFetchingOwner, _) {
          final bool isLoadingOwner =
              isFetchingOwner || ownedState is FetchInitial<List<PillarInfo>>;
          return Padding(
            padding: const EdgeInsets.only(top: 12),
            child: SyriusCard(
              padding: const EdgeInsets.all(20),
              child: Row(
                children: <Widget>[
                  if (isLoadingOwner)
                    const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  else if (isOwnerError)
                    Icon(
                      Icons.error_outline_rounded,
                      size: 20,
                      color: tokens.error,
                    )
                  else
                    Icon(
                      Icons.schedule_rounded,
                      size: 20,
                      color: tokens.infoForeground,
                    ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      '${_pendingRegisteredPillarName!} · $statusText',
                      style: TextStyle(
                        fontSize: 13.5,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  SyriusPillButton(
                    label: context.l10n.retry,
                    icon: Icons.refresh_rounded,
                    compact: true,
                    isLoading: isLoadingOwner,
                    onPressed: isLoadingOwner
                        ? null
                        : () => _refreshPendingPillar(context),
                  ),
                ],
              ),
            ),
          );
        },
      );
    }

    _ensurePillarQsrInfoLoaded();
    final FetchState<CreatePillarQsrInfoData> qsrInfoState = context
        .watch<CreatePillarQsrInfoBloc>()
        .state;
    final CreatePillarQsrInfoData? qsrInfo =
        qsrInfoState is FetchPopulated<CreatePillarQsrInfoData>
        ? qsrInfoState.data
        : null;
    final bool withdrawingQsr =
        context.watch<PillarWithdrawQsrBloc>().state
            is PillarWithdrawQsrLoading;
    final bool depositingQsr =
        context.watch<PillarDepositQsrBloc>().state is PillarDepositQsrLoading;

    final double uptime = p.expectedMomentums > 0
        ? (p.producedMomentums / p.expectedMomentums) * 100
        : 0;
    final String depositedText = qsrInfo != null
        ? '${_formatRaw(qsrInfo.deposit, coinDecimals)} ${kQsrCoin.symbol}'
        : '—';
    final String slotCostSuffix = qsrInfo != null
        ? ' ${context.l10n.ofAmount(_formatRaw(qsrInfo.cost, coinDecimals))}'
        : '';
    final String? lockedFiat = uiPrefs.showFiatValues && fiatService != null
        ? fiatService.formatTokenUsd(
            tokenStandard: kZnnCoin.tokenStandard,
            rawAmount: pillarRegisterZnnAmount,
            decimals: kZnnCoin.decimals,
            approximate: true,
            hidden: uiPrefs.hideBalances,
          )
        : null;

    final String formattedPillarWeight = _compactFormat.format(
      double.tryParse(p.weight.addDecimals(kZnnCoin.decimals)) ?? 0,
    );

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: SyriusCard(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const SyriusHoverLottie(
              assetPath: 'assets/lottie/ic_anim_pillar.json',
              width: 132,
              height: 132,
              fallbackIcon: Icons.dns_outlined,
            ),
            const SizedBox(width: 20),
            Expanded(
              flex: 4,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  SyriusKeyValueRow(
                    label: context.l10n.lockedText,
                    value: Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: <Widget>[
                        Text(
                          '15,000 ${kZnnCoin.symbol}',
                          style: tokens.monoStyle(fontWeight: FontWeight.w600),
                        ),
                        if (lockedFiat != null)
                          Text(
                            lockedFiat,
                            style: tokens.monoStyle(
                              fontSize: 12,
                              color: tokens.textMuted,
                            ),
                          ),
                      ],
                    ),
                  ),
                  SyriusKeyValueRow(
                    label: context.l10n.producer,
                    value: _buildCopyableAddress(
                      tokens,
                      copyKey: 'mine_producer_${p.name}',
                      address: p.producerAddress.toString(),
                    ),
                  ),
                  SyriusKeyValueRow(
                    label: context.l10n.reward,
                    value: _buildCopyableAddress(
                      tokens,
                      copyKey: 'mine_reward_${p.name}',
                      address: p.withdrawAddress.toString(),
                    ),
                  ),
                  SyriusKeyValueRow(
                    label: context.l10n.momentums,
                    value: Text(
                      context.l10n.producedOfExpectedMomentums(
                        _intFormat.format(p.producedMomentums),
                        _intFormat.format(p.expectedMomentums),
                        uptime.toStringAsFixed(1),
                      ),
                      style: tokens.monoStyle(fontSize: 12.5),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              flex: 4,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  SyriusKeyValueRow(
                    label: context.l10n.depositedText,
                    value: Text.rich(
                      TextSpan(
                        children: <InlineSpan>[
                          TextSpan(
                            text: depositedText,
                            style: tokens.monoStyle(
                              fontSize: 12.5,
                              color: tokens.textPrimary,
                            ),
                          ),
                          if (slotCostSuffix.isNotEmpty)
                            TextSpan(
                              text: slotCostSuffix,
                              style: tokens.monoStyle(
                                fontSize: 12.5,
                                color: tokens.textSecondary,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  SyriusKeyValueRow(
                    label: context.l10n.revocable,
                    value: Align(
                      alignment: Alignment.centerLeft,
                      child: p.isRevocable
                          ? SyriusStatusBadge(
                              label: context.l10n.unlocked,
                              tone: SyriusBadgeTone.success,
                            )
                          : SyriusStatusBadge(
                              label: _formatCooldown(context, p.revokeCooldown),
                              tone: SyriusBadgeTone.info,
                              icon: Icons.schedule_rounded,
                            ),
                    ),
                  ),
                  SyriusKeyValueRow(
                    label: context.l10n.sharing,
                    value: Text(
                      context.l10n.blockAndDelegateShare(
                        p.giveMomentumRewardPercentage,
                        p.giveDelegateRewardPercentage,
                      ),
                      style: tokens.monoStyle(fontSize: 12.5),
                    ),
                  ),
                  SyriusKeyValueRow(
                    label: context.l10n.weight,
                    value: Text(
                      '$formattedPillarWeight ${kZnnCoin.symbol}',
                      style: tokens.monoStyle(fontSize: 12.5),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 20),
            SizedBox(
              width: 170,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  SyriusPillButton(
                    label: context.l10n.update,
                    icon: Icons.edit_outlined,
                    compact: true,
                    onPressed: () => unawaited(_openUpdatePillar(context, p)),
                  ),
                  const SizedBox(height: 8),
                  SyriusPillButton(
                    label: context.l10n.depositQsr,
                    icon: Icons.arrow_downward_rounded,
                    compact: true,
                    isLoading: depositingQsr,
                    onPressed: depositingQsr
                        ? null
                        : () => unawaited(
                            _showQsrDepositDialog(context, isSentinel: false),
                          ),
                  ),
                  const SizedBox(height: 8),
                  SyriusPillButton(
                    label: context.l10n.withdrawQsr,
                    icon: Icons.arrow_upward_rounded,
                    compact: true,
                    isLoading: withdrawingQsr,
                    onPressed:
                        !withdrawingQsr &&
                            qsrInfo != null &&
                            qsrInfo.deposit > BigInt.zero
                        ? () => _pillarWithdrawQsrBloc.add(
                            PillarWithdrawQsrRequested(
                              address: Address.parse(kSelectedAddress!),
                            ),
                          )
                        : null,
                  ),
                  const SizedBox(height: 8),
                  RevokePillarButton(
                    pillarName: p.name,
                    enabled: p.isRevocable,
                    disabledTooltip: p.isRevocable
                        ? null
                        : context.l10n.revocableIn(
                            _formatCooldown(context, p.revokeCooldown),
                          ),
                    onRevoked: () {
                      setState(() => _showMyPillarPanel = false);
                      _pillarsBloc.add(const InfiniteListRefreshRequested());
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSentinelTopBar(
    BuildContext context,
    SyriusThemeTokens tokens,
    AppUiPreferencesNotifier uiPrefs,
    FiatPriceService? fiatService,
  ) {
    final FeatureDisplayMode sentinelMode = uiPrefs.sentinelMode;
    if (sentinelMode == FeatureDisplayMode.off) {
      return const SizedBox.shrink();
    }

    final FetchState<List<SentinelInfo>> ownedState = context
        .watch<SentinelsByOwnerBloc>()
        .state;
    final SentinelInfo? owned =
        ownedState is FetchPopulated<List<SentinelInfo>> &&
            ownedState.data.isNotEmpty
        ? ownedState.data.first
        : null;

    if (sentinelMode == FeatureDisplayMode.auto && owned == null) {
      return const SizedBox.shrink();
    }

    final FetchState<UncollectedReward> rewardState = context
        .watch<UncollectedSentinelRewardsBloc>()
        .state;
    final bool sentinelWithdrawing =
        context.watch<SentinelWithdrawQsrBloc>().state
            is SentinelWithdrawQsrLoading;

    return SyriusCard(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      child: Row(
        children: <Widget>[
          const SyriusHoverLottie(
            assetPath: 'assets/lottie/ic_anim_sentinel.json',
            width: 48,
            height: 48,
            fallbackIcon: Icons.shield_outlined,
          ),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                context.l10n.yourSentinel.toUpperCase(),
                style: tokens.microLabelStyle(),
              ),
              const SizedBox(height: 4),
              Row(
                children: <Widget>[
                  Text(
                    owned != null
                        ? ZenonAddressUtils.getLabel(owned.owner.toString())
                        : context.l10n.noneYet,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: owned != null
                          ? tokens.textPrimary
                          : tokens.textMuted,
                    ),
                  ),
                  if (owned != null) ...<Widget>[
                    const SizedBox(width: 10),
                    SyriusStatusBadge(
                      label: owned.active
                          ? context.l10n.active
                          : context.l10n.revoked,
                      tone: owned.active
                          ? SyriusBadgeTone.success
                          : SyriusBadgeTone.neutral,
                      leadingDot: owned.active,
                    ),
                  ],
                ],
              ),
            ],
          ),
          const SizedBox(width: 28),
          ..._buildUncollectedRewardsControls(
            context,
            tokens,
            uiPrefs,
            fiatService: fiatService,
            rewardState: rewardState,
            includeQsr: true,
            onCollect: () => _collectSentinelRewards(context),
            onRetry: () => _retrySentinelRewards(context),
          ),
          if (owned != null) ...<Widget>[
            const SizedBox(width: 24),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  context.l10n.revocable.toUpperCase(),
                  style: tokens.microLabelStyle(),
                ),
                const SizedBox(height: 5),
                SyriusStatusBadge(
                  label: owned.isRevocable
                      ? context.l10n.now
                      : _formatCooldown(context, owned.revokeCooldown),
                  tone: owned.isRevocable
                      ? SyriusBadgeTone.success
                      : SyriusBadgeTone.info,
                  icon: Icons.schedule_rounded,
                ),
              ],
            ),
          ],
          const Spacer(),
          SyriusGhostButton(
            label: context.l10n.rewards,
            icon: Icons.bar_chart_rounded,
            onPressed: () => _showRewardsModal(context, isSentinel: true),
          ),
          const SizedBox(width: 4),
          PopupMenuButton<String>(
            color: tokens.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
              side: BorderSide(color: tokens.border),
            ),
            icon: Icon(Icons.more_horiz, color: tokens.textSecondary),
            onSelected: (String value) {
              if (value == 'deposit') {
                unawaited(_showQsrDepositDialog(context, isSentinel: true));
              } else if (value == 'withdraw' && !sentinelWithdrawing) {
                final String? addr = kSelectedAddress;
                if (addr != null) {
                  _sentinelWithdrawQsrBloc.add(
                    SentinelWithdrawQsrRequested(address: Address.parse(addr)),
                  );
                }
              } else if (value == 'disassemble') {
                unawaited(_confirmAndRevokeSentinel(context));
              }
            },
            itemBuilder: (_) => <PopupMenuEntry<String>>[
              PopupMenuItem<String>(
                value: 'deposit',
                child: Text(
                  context.l10n.depositQsr,
                  style: TextStyle(color: tokens.textPrimary),
                ),
              ),
              PopupMenuItem<String>(
                value: 'withdraw',
                enabled: !sentinelWithdrawing,
                child: Text(
                  context.l10n.withdrawQsr,
                  style: TextStyle(color: tokens.textPrimary),
                ),
              ),
              if (owned != null && owned.active)
                PopupMenuItem<String>(
                  value: 'disassemble',
                  enabled: owned.isRevocable,
                  child: Text(
                    context.l10n.disassemble,
                    style: TextStyle(
                      color: owned.isRevocable
                          ? tokens.error
                          : tokens.textMuted,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _confirmAndRevokeSentinel(BuildContext context) async {
    final bool confirmed = await showSyriusPasswordConfirmDialog(
      context: context,
      title: context.l10n.disassemble,
      description: context.l10n.disassembleSentinelPermanentlyRevokes,
      confirmLabel: context.l10n.disassemble,
      wrongPasswordText: context.l10n.incorrectPassword,
      requireDoubleConfirm: true,
      secondStepTitle: context.l10n.disassemble,
      secondStepDescription: context.l10n.actionCannotBeUndoneConfirmOnceMore,
      secondStepConfirmLabel: context.l10n.disassemble,
      verifyPassword: _verifyWalletPassword,
    );
    if (confirmed && mounted) {
      _revokeSentinelBloc.add(const RevokeSentinelRequested());
    }
  }

  static Future<bool> _verifyWalletPassword(String password) async {
    final String? walletPath = kWalletPath;
    if (walletPath == null || walletPath.isEmpty) {
      return false;
    }
    try {
      final WalletFile walletFile = await WalletUtils.decryptWalletFile(
        walletPath,
        password,
      );
      try {
        return true;
      } finally {
        await walletFile.close();
      }
    } on Object {
      return false;
    }
  }

  Widget _buildTableCard(
    BuildContext context,
    SyriusThemeTokens tokens,
    AppUiPreferencesNotifier uiPrefs,
  ) {
    final List<PillarInfo> loadedPillars =
        context.watch<PillarsBloc>().state.data ?? const <PillarInfo>[];
    final List<SentinelInfo> loadedSentinels =
        context.watch<SentinelsBloc>().state.data ?? const <SentinelInfo>[];
    final int pillarsCount = _pillarsBloc.totalCount ?? loadedPillars.length;
    final int sentinelsCount =
        _sentinelsBloc.totalCount ?? loadedSentinels.length;

    final FetchState<List<SentinelInfo>> ownedSentinelState = context
        .watch<SentinelsByOwnerBloc>()
        .state;
    final bool ownsSentinel =
        ownedSentinelState is FetchPopulated<List<SentinelInfo>> &&
        ownedSentinelState.data.isNotEmpty;
    final bool showSentinelSpawn =
        uiPrefs.sentinelMode != FeatureDisplayMode.off && !ownsSentinel;

    return SyriusCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 14, 0),
            child: Row(
              children: <Widget>[
                _UnderlineTabButton(
                  label: context.l10n.pillars,
                  count: pillarsCount,
                  active: _activeSubTab == NodesSubTab.pillars,
                  onTap: () =>
                      setState(() => _activeSubTab = NodesSubTab.pillars),
                ),
                const SizedBox(width: 20),
                _UnderlineTabButton(
                  label: context.l10n.sentinels,
                  count: sentinelsCount,
                  active: _activeSubTab == NodesSubTab.sentinels,
                  onTap: () =>
                      setState(() => _activeSubTab = NodesSubTab.sentinels),
                ),
                const Spacer(),
                if (_activeSubTab == NodesSubTab.pillars) ...<Widget>[
                  SizedBox(
                    width: 200,
                    height: 34,
                    child: ValueListenableBuilder<TextEditingValue>(
                      valueListenable: _searchController,
                      builder: (_, TextEditingValue val, _) {
                        return TextField(
                          controller: _searchController,
                          focusNode: _searchFocusNode,
                          onChanged: (_) => setState(() {}),
                          style: TextStyle(
                            fontSize: 12.5,
                            color: tokens.textPrimary,
                          ),
                          decoration: InputDecoration(
                            isDense: true,
                            filled: true,
                            fillColor: tokens.surfaceSubtle,
                            hintText: context.l10n.searchScreensPlaceholder,
                            hintStyle: TextStyle(
                              fontSize: 12.5,
                              color: tokens.textMuted,
                            ),
                            prefixIcon: Icon(
                              Icons.search,
                              size: 16,
                              color: tokens.textMuted,
                            ),
                            prefixIconConstraints: const BoxConstraints(
                              minWidth: 34,
                              minHeight: 34,
                            ),
                            suffixIcon: val.text.isNotEmpty
                                ? IconButton(
                                    padding: EdgeInsets.zero,
                                    iconSize: 14,
                                    onPressed: () {
                                      _searchController.clear();
                                      setState(() {});
                                    },
                                    icon: Icon(
                                      Icons.close,
                                      color: tokens.textMuted,
                                    ),
                                  )
                                : null,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(9),
                              borderSide: BorderSide(color: tokens.border),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(9),
                              borderSide: BorderSide(
                                color: tokens.borderStrong,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  _buildPillarSortMenu(context, tokens),
                ] else if (showSentinelSpawn)
                  SyriusPillButton(
                    label: context.l10n.spawn,
                    icon: Icons.add_rounded,
                    compact: true,
                    onPressed: () => unawaited(_openSpawnSentinel(context)),
                  ),
              ],
            ),
          ),
          const SyriusDivider(),
          Expanded(
            child: _activeSubTab == NodesSubTab.pillars
                ? _buildPillarsList(context, tokens, uiPrefs)
                : _buildSentinelsList(context, tokens),
          ),
        ],
      ),
    );
  }

  Widget _buildPillarSortMenu(BuildContext context, SyriusThemeTokens tokens) {
    String labelFor(_PillarSortField field) => switch (field) {
      _PillarSortField.weight => context.l10n.weight,
      _PillarSortField.apr => context.l10n.aprEst,
      _PillarSortField.uptime => context.l10n.uptime,
      _PillarSortField.name => context.l10n.name,
    };

    return PopupMenuButton<_PillarSortField>(
      color: tokens.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: tokens.border),
      ),
      onSelected: (_PillarSortField selected) {
        setState(() => _sortField = selected);
      },
      itemBuilder: (_) => _PillarSortField.values.map((_PillarSortField f) {
        final bool active = f == _sortField;
        return PopupMenuItem<_PillarSortField>(
          value: f,
          child: Row(
            children: <Widget>[
              SizedBox(
                width: 18,
                child: active
                    ? Icon(
                        Icons.check_rounded,
                        size: 15,
                        color: tokens.znnGreen,
                      )
                    : null,
              ),
              const SizedBox(width: 6),
              Text(
                labelFor(f),
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                  color: active ? tokens.textPrimary : tokens.textSecondary,
                ),
              ),
            ],
          ),
        );
      }).toList(),
      child: IgnorePointer(
        child: SyriusPillButton(
          label: labelFor(_sortField),
          icon: Icons.swap_vert_rounded,
          compact: true,
          onPressed: () {},
        ),
      ),
    );
  }

  Widget _buildPillarsList(
    BuildContext context,
    SyriusThemeTokens tokens,
    AppUiPreferencesNotifier uiPrefs,
  ) {
    final FetchState<DelegationInfo> delState = context
        .watch<DelegationStatsBloc>()
        .state;
    final String? delegatedName = delState is FetchPopulated<DelegationInfo>
        ? delState.data.name
        : null;
    final MultipleBalanceState balState = context
        .watch<MultipleBalanceBloc>()
        .state;
    final BigInt znnBal =
        balState.data?[kSelectedAddress]?.znn() ?? BigInt.zero;
    final bool canDelegate = znnBal >= kMinDelegationAmount;

    return BlocBuilder<PillarsBloc, InfiniteListState<PillarInfo>>(
      builder: (BuildContext context, InfiniteListState<PillarInfo> state) {
        final List<PillarInfo> loaded = state.data ?? const <PillarInfo>[];
        return switch (state.status) {
          InfiniteListStatus.initial => const SyriusLoadingWidget(),
          InfiniteListStatus.failure when loaded.isEmpty => SyriusErrorWidget(
            state.error!,
          ),
          InfiniteListStatus.failure ||
          InfiniteListStatus.success => _buildPillarsTable(
            context,
            tokens,
            uiPrefs,
            pillars: loaded,
            hasReachedMax: state.hasReachedMax,
            hasLoadMoreError: state.status == InfiniteListStatus.failure,
            delegatedName: delegatedName,
            canDelegate: canDelegate,
          ),
        };
      },
    );
  }

  Widget _buildPillarsTable(
    BuildContext context,
    SyriusThemeTokens tokens,
    AppUiPreferencesNotifier uiPrefs, {
    required List<PillarInfo> pillars,
    required bool hasReachedMax,
    required String? delegatedName,
    required bool canDelegate,
    bool hasLoadMoreError = false,
  }) {
    final int? totalCount = _pillarsBloc.totalCount;
    final bool hasCompleteNetworkTotals = totalCount != null && totalCount > 0
        ? pillars.length >= totalCount
        : hasReachedMax;

    BigInt totalWeight = BigInt.zero;
    int totalProducedMomentums = 0;
    if (hasCompleteNetworkTotals) {
      for (final PillarInfo p in pillars) {
        totalWeight += p.weight;
        totalProducedMomentums += p.producedMomentums;
      }
    }

    double? aprFor(PillarInfo p) {
      if (!hasCompleteNetworkTotals) {
        return null;
      }
      return estimatePillarDelegationApr(
        pillar: p,
        totalWeight: totalWeight,
        totalProducedMomentums: totalProducedMomentums,
      );
    }

    final String query = _searchController.text.trim().toLowerCase();
    final List<PillarInfo> filtered = pillars
        .where(
          (PillarInfo p) =>
              query.isEmpty ||
              p.name.toLowerCase().contains(query) ||
              p.producerAddress.toString().toLowerCase().contains(query),
        )
        .toList();

    switch (_sortField) {
      case _PillarSortField.weight:
        filtered.sort(
          (PillarInfo a, PillarInfo b) => b.weight.compareTo(a.weight),
        );
      case _PillarSortField.apr:
        if (hasCompleteNetworkTotals) {
          filtered.sort(
            (PillarInfo a, PillarInfo b) =>
                (aprFor(b) ?? 0).compareTo(aprFor(a) ?? 0),
          );
        }
      case _PillarSortField.uptime:
        filtered.sort((PillarInfo a, PillarInfo b) {
          final double ua = a.expectedMomentums > 0
              ? a.producedMomentums / a.expectedMomentums
              : 0;
          final double ub = b.expectedMomentums > 0
              ? b.producedMomentums / b.expectedMomentums
              : 0;
          return ub.compareTo(ua);
        });
      case _PillarSortField.name:
        filtered.sort(
          (PillarInfo a, PillarInfo b) =>
              a.name.toLowerCase().compareTo(b.name.toLowerCase()),
        );
    }

    if (filtered.isEmpty && hasReachedMax) {
      return SyriusEmptyState(message: context.l10n.noneYet);
    }

    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
          child: Row(
            children: <Widget>[
              Expanded(
                flex: 3,
                child: Text(
                  context.l10n.name.toUpperCase(),
                  style: tokens.microLabelStyle(),
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  context.l10n.weight.toUpperCase(),
                  textAlign: TextAlign.right,
                  style: tokens.microLabelStyle(),
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  context.l10n.shares.toUpperCase(),
                  textAlign: TextAlign.right,
                  style: tokens.microLabelStyle(),
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  context.l10n.uptime.toUpperCase(),
                  textAlign: TextAlign.right,
                  style: tokens.microLabelStyle(),
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  context.l10n.aprEst.toUpperCase(),
                  textAlign: TextAlign.right,
                  style: tokens.microLabelStyle(),
                ),
              ),
              const SizedBox(width: 112),
            ],
          ),
        ),
        const SyriusDivider(),
        Expanded(
          child: SyriusPaginatedListView(
            itemCount: filtered.length,
            hasReachedMax: hasReachedMax,
            hasLoadMoreError: hasLoadMoreError,
            isLoadingMore: _pillarsBloc.isLoadingMoreListenable,
            dataIdentity: pillars,
            separatorBuilder: (_, _) => const SyriusDivider(),
            onLoadMore: () =>
                _pillarsBloc.add(const InfiniteListMoreRequested()),
            itemBuilder: (BuildContext context, int index) {
              final PillarInfo p = filtered[index];
              final bool isMine = p.ownerAddress.toString() == kSelectedAddress;
              final bool isDelegated = delegatedName == p.name;
              final bool isExpanded = _expandedPillarName == p.name;
              final double uptime = p.expectedMomentums > 0
                  ? (p.producedMomentums / p.expectedMomentums) * 100
                  : 0;
              final double? apr = aprFor(p);
              final String aprLabel = apr == null
                  ? '—'
                  : apr <= 0.05
                  ? '0%'
                  : '${apr.toStringAsFixed(1)}%';
              final double weightVal =
                  double.tryParse(p.weight.addDecimals(kZnnCoin.decimals)) ?? 0;

              return AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                color: isExpanded ? tokens.surfaceElevated : Colors.transparent,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    InkWell(
                      onTap: () => setState(() {
                        _expandedPillarName = isExpanded ? null : p.name;
                      }),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 12,
                        ),
                        child: Row(
                          children: <Widget>[
                            Expanded(
                              flex: 3,
                              child: Row(
                                children: <Widget>[
                                  Icon(
                                    isExpanded
                                        ? Icons.keyboard_arrow_down_rounded
                                        : Icons.chevron_right_rounded,
                                    size: 16,
                                    color: tokens.textMuted,
                                  ),
                                  const SizedBox(width: 8),
                                  Flexible(
                                    child: Text(
                                      p.name,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w500,
                                        color: tokens.textPrimary,
                                      ),
                                    ),
                                  ),
                                  if (isMine) ...<Widget>[
                                    const SizedBox(width: 8),
                                    SyriusStatusBadge(
                                      label: context.l10n.yours,
                                      tone: SyriusBadgeTone.success,
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            Expanded(
                              flex: 2,
                              child: Text(
                                '${_compactFormat.format(weightVal)} ZNN',
                                textAlign: TextAlign.right,
                                style: tokens.monoStyle(),
                              ),
                            ),
                            Expanded(
                              flex: 2,
                              child: Text(
                                '${p.giveMomentumRewardPercentage}% / '
                                '${p.giveDelegateRewardPercentage}%',
                                textAlign: TextAlign.right,
                                style: tokens.monoStyle(
                                  color: tokens.textSecondary,
                                ),
                              ),
                            ),
                            Expanded(
                              flex: 2,
                              child: Text(
                                '${uptime.toStringAsFixed(1)}%',
                                textAlign: TextAlign.right,
                                style: tokens.monoStyle(),
                              ),
                            ),
                            Expanded(
                              flex: 2,
                              child: Text(
                                aprLabel,
                                textAlign: TextAlign.right,
                                style: tokens.monoStyle(
                                  color: apr == null || apr <= 0.05
                                      ? tokens.textMuted
                                      : tokens.textPrimary,
                                ),
                              ),
                            ),
                            SizedBox(
                              width: 112,
                              child: Align(
                                alignment: Alignment.centerRight,
                                child: isDelegated
                                    ? SyriusPillButton(
                                        label: context.l10n.delegated,
                                        compact: true,
                                        onPressed: null,
                                      )
                                    : SyriusPillButton(
                                        label: context.l10n.delegateKey
                                            .capitalize(),
                                        compact: true,
                                        isLoading:
                                            _delegatingPillarName == p.name,
                                        onPressed: canDelegate
                                            ? () {
                                                setState(
                                                  () => _delegatingPillarName =
                                                      p.name,
                                                );
                                                _delegationBloc.add(
                                                  DelegationRequested(
                                                    address: Address.parse(
                                                      kSelectedAddress!,
                                                    ),
                                                    pillarName: p.name,
                                                  ),
                                                );
                                              }
                                            : null,
                                      ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    AnimatedSize(
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      alignment: Alignment.topCenter,
                      child: isExpanded
                          ? Padding(
                              padding: const EdgeInsets.fromLTRB(42, 2, 24, 12),
                              child: Row(
                                children: <Widget>[
                                  Expanded(
                                    child: Column(
                                      children: <Widget>[
                                        SyriusKeyValueRow(
                                          label: context.l10n.producer,
                                          value: _buildCopyableAddress(
                                            tokens,
                                            copyKey: 'row_producer_${p.name}',
                                            address: p.producerAddress
                                                .toString(),
                                          ),
                                        ),
                                        SyriusKeyValueRow(
                                          label: context.l10n.reward,
                                          value: _buildCopyableAddress(
                                            tokens,
                                            copyKey: 'row_reward_${p.name}',
                                            address: p.withdrawAddress
                                                .toString(),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Expanded(
                                    child: Column(
                                      children: <Widget>[
                                        SyriusKeyValueRow(
                                          label: context.l10n.momentums,
                                          value: Text(
                                            context.l10n
                                                .producedOfExpectedMomentums(
                                                  _intFormat.format(
                                                    p.producedMomentums,
                                                  ),
                                                  _intFormat.format(
                                                    p.expectedMomentums,
                                                  ),
                                                  uptime.toStringAsFixed(1),
                                                ),
                                            style: tokens.monoStyle(
                                              fontSize: 12.5,
                                            ),
                                          ),
                                        ),
                                        SyriusKeyValueRow(
                                          label: context.l10n.rank,
                                          value: Row(
                                            children: <Widget>[
                                              Text(
                                                '#${p.rank}',
                                                style: tokens.monoStyle(
                                                  fontSize: 12.5,
                                                  color: tokens.textPrimary,
                                                ),
                                              ),
                                              const SizedBox(width: 14),
                                              InkWell(
                                                onTap: () => unawaited(
                                                  NavigationUtils.openUrl(
                                                    '${uiPrefs.selectedExplorer}/pillar/${p.ownerAddress}',
                                                  ),
                                                ),
                                                child: Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: <Widget>[
                                                    Icon(
                                                      Icons.open_in_new_rounded,
                                                      size: 13,
                                                      color: tokens.textMuted,
                                                    ),
                                                    const SizedBox(width: 5),
                                                    Text(
                                                      context.l10n.explorer
                                                          .toLowerCase(),
                                                      style: TextStyle(
                                                        fontSize: 12.5,
                                                        color: tokens
                                                            .textSecondary,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildCopyableAddress(
    SyriusThemeTokens tokens, {
    required String copyKey,
    required String address,
  }) {
    final bool copied = _copiedKey == copyKey;
    return Row(
      children: <Widget>[
        Text(
          _shorten(address),
          style: tokens.monoStyle(fontSize: 12.5, color: tokens.textSecondary),
        ),
        const SizedBox(width: 6),
        Tooltip(
          message: copied ? context.l10n.copiedToClipboard : address,
          child: InkWell(
            borderRadius: BorderRadius.circular(4),
            onTap: () => _copyWithFeedback(copyKey, address),
            child: Padding(
              padding: const EdgeInsets.all(2),
              child: Icon(
                copied ? Icons.check_rounded : Icons.copy_rounded,
                size: 13,
                color: copied ? tokens.znnGreen : tokens.textMuted,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSentinelsList(BuildContext context, SyriusThemeTokens tokens) {
    return BlocBuilder<SentinelsBloc, InfiniteListState<SentinelInfo>>(
      builder: (BuildContext context, InfiniteListState<SentinelInfo> state) {
        final List<SentinelInfo> loaded = state.data ?? const <SentinelInfo>[];
        return switch (state.status) {
          InfiniteListStatus.initial => const SyriusLoadingWidget(),
          InfiniteListStatus.failure when loaded.isEmpty => SyriusErrorWidget(
            state.error!,
          ),
          InfiniteListStatus.failure ||
          InfiniteListStatus.success => _buildSentinelsTable(
            context,
            tokens,
            loaded,
            hasReachedMax: state.hasReachedMax,
            hasLoadMoreError: state.status == InfiniteListStatus.failure,
          ),
        };
      },
    );
  }

  Widget _buildSentinelsTable(
    BuildContext context,
    SyriusThemeTokens tokens,
    List<SentinelInfo> sentinels, {
    required bool hasReachedMax,
    bool hasLoadMoreError = false,
  }) {
    if (sentinels.isEmpty) {
      return SyriusEmptyState(message: context.l10n.noneYet);
    }

    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
          child: Row(
            children: <Widget>[
              Expanded(
                flex: 3,
                child: Text(
                  context.l10n.owner.toUpperCase(),
                  style: tokens.microLabelStyle(),
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  context.l10n.registered.toUpperCase(),
                  style: tokens.microLabelStyle(),
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  context.l10n.revocable.toUpperCase(),
                  style: tokens.microLabelStyle(),
                ),
              ),
              SizedBox(
                width: 110,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Text(
                    context.l10n.status.toUpperCase(),
                    style: tokens.microLabelStyle(),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SyriusDivider(),
        Expanded(
          child: SyriusPaginatedListView(
            itemCount: sentinels.length,
            hasReachedMax: hasReachedMax,
            hasLoadMoreError: hasLoadMoreError,
            isLoadingMore: _sentinelsBloc.isLoadingMoreListenable,
            dataIdentity: sentinels,
            separatorBuilder: (_, _) => const SyriusDivider(),
            onLoadMore: () =>
                _sentinelsBloc.add(const InfiniteListMoreRequested()),
            itemBuilder: (BuildContext context, int index) {
              final SentinelInfo s = sentinels[index];
              final bool isMine = s.owner.toString() == kSelectedAddress;
              return Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 12,
                ),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      flex: 3,
                      child: Row(
                        children: <Widget>[
                          Flexible(
                            child: Text(
                              isMine
                                  ? ZenonAddressUtils.getLabel(
                                      s.owner.toString(),
                                    )
                                  : _shorten(s.owner.toString()),
                              overflow: TextOverflow.ellipsis,
                              style: tokens.monoStyle(),
                            ),
                          ),
                          if (isMine) ...<Widget>[
                            const SizedBox(width: 8),
                            SyriusStatusBadge(
                              label: context.l10n.yours,
                              tone: SyriusBadgeTone.success,
                            ),
                          ],
                        ],
                      ),
                    ),
                    Expanded(
                      flex: 2,
                      child: Text(
                        _formatAge(context, s.registrationTimestamp),
                        style: TextStyle(
                          fontSize: 13,
                          color: tokens.textSecondary,
                        ),
                      ),
                    ),
                    Expanded(
                      flex: 2,
                      child: Text(
                        s.isRevocable
                            ? context.l10n.now
                            : _formatCooldown(context, s.revokeCooldown),
                        style: TextStyle(
                          fontSize: 13,
                          color: tokens.textSecondary,
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 110,
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: SyriusStatusBadge(
                          label: s.active
                              ? context.l10n.active
                              : context.l10n.revoked,
                          tone: s.active
                              ? SyriusBadgeTone.success
                              : SyriusBadgeTone.neutral,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Future<void> _showQsrDepositDialog(
    BuildContext context, {
    required bool isSentinel,
  }) async {
    final String? address = kSelectedAddress;
    if (address == null) {
      return;
    }
    final BigInt availableQsr =
        context.read<MultipleBalanceBloc>().state.data?[address]?.getBalance(
          kQsrCoin.tokenStandard,
        ) ??
        BigInt.zero;
    final TextEditingController controller = TextEditingController();

    final BigInt? depositAmount = await showSyriusBlurredDialog<BigInt>(
      context: context,
      maxWidth: 440,
      builder: (BuildContext dialogContext) {
        final SyriusThemeTokens tokens = dialogContext.syriusTheme;
        return StatefulBuilder(
          builder: (BuildContext ctx, StateSetter setDialogState) {
            final String text = controller.text.trim();
            final String? error = text.isNotEmpty
                ? InputValidators.correctValue(
                    text,
                    availableQsr,
                    kQsrCoin.decimals,
                    BigInt.one,
                    canBeEqualToMin: true,
                    l10n: ctx.l10n,
                  )
                : null;
            final bool valid = text.isNotEmpty && error == null;
            return SyriusModalShell(
              title: ctx.l10n.depositQsr,
              actions: <Widget>[
                SyriusPillButton(
                  label: ctx.l10n.cancel,
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
                SyriusGradientButton(
                  label: ctx.l10n.deposit,
                  height: 36,
                  onPressed: valid
                      ? () => Navigator.of(
                          ctx,
                        ).pop(text.extractDecimals(kQsrCoin.decimals))
                      : null,
                ),
              ],
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    ctx.l10n.amount.toUpperCase(),
                    style: tokens.microLabelStyle(),
                  ),
                  const SizedBox(height: 6),
                  TextField(
                    controller: controller,
                    onChanged: (_) => setDialogState(() {}),
                    inputFormatters: FormatUtils.getAmountTextInputFormatters(
                      controller.text,
                    ),
                    style: tokens.monoStyle(
                      fontSize: 15,
                      color: tokens.textPrimary,
                    ),
                    decoration: InputDecoration(
                      isDense: true,
                      filled: true,
                      fillColor: tokens.surfaceElevated,
                      hintText: '0',
                      errorText: error,
                      suffixIcon: Padding(
                        padding: const EdgeInsets.only(right: 10),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            InkWell(
                              onTap: availableQsr > BigInt.zero
                                  ? () => setDialogState(() {
                                      controller.text = availableQsr
                                          .addDecimals(kQsrCoin.decimals);
                                    })
                                  : null,
                              child: Text(
                                ctx.l10n.max,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: tokens.qsrBlue,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              ctx.l10n.ofAmountSymbol(
                                _formatRaw(availableQsr, kQsrCoin.decimals),
                                kQsrCoin.symbol,
                              ),
                              style: tokens.monoStyle(
                                fontSize: 12,
                                color: tokens.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
    controller.dispose();

    if (depositAmount != null && mounted) {
      final Address addr = Address.parse(address);
      if (isSentinel) {
        _sentinelDepositQsrBloc.add(
          SentinelDepositQsrRequested(address: addr, amount: depositAmount),
        );
      } else {
        _pillarDepositQsrBloc.add(
          PillarDepositQsrRequested(address: addr, amount: depositAmount),
        );
      }
    }
  }

  void _collectPillarRewards(BuildContext context) {
    setState(() => _collecting = true);
    _sendTransactionBloc.add(
      SendTransactionInitiateFromBlock(
        block: zenon!.embedded.pillar.collectReward(),
        fromAddress: kSelectedAddress!,
        reasonForGeneratingPlasma: context.l10n.collectPillarRewards,
      ),
    );
  }

  void _collectSentinelRewards(BuildContext context) {
    setState(() => _collecting = true);
    _sendTransactionBloc.add(
      SendTransactionInitiateFromBlock(
        block: zenon!.embedded.sentinel.collectReward(),
        fromAddress: kSelectedAddress!,
        reasonForGeneratingPlasma: context.l10n.collectSentinelRewards,
      ),
    );
  }

  void _refreshPendingPillar(BuildContext context) {
    _pillarsBloc.add(const InfiniteListRefreshRequested());
    final String? selected = kSelectedAddress;
    if (selected != null) {
      context.read<PillarsByOwnerBloc>().add(
        FetchRequestData(address: Address.parse(selected)),
      );
    }
  }

  Future<void> _openUpdatePillar(
    BuildContext context,
    PillarInfo pillarInfo,
  ) async {
    final PillarsByOwnerBloc ownerBloc = context.read<PillarsByOwnerBloc>();
    final bool? updated = await Navigator.push<bool>(
      context,
      MaterialPageRoute<bool>(
        builder: (_) => StepperScreen(
          breadcrumbParent: context.l10n.nodes,
          title: context.l10n.updatePillar,
          stepper: UpdatePillarStepperPage(pillarInfo: pillarInfo),
          onStepperNotificationSeeMorePressed:
              widget.onStepperNotificationSeeMorePressed,
        ),
      ),
    );
    if (!mounted) {
      return;
    }
    if (updated ?? false) {
      _pillarsBloc.add(const InfiniteListRefreshRequested());
      final String? selected = kSelectedAddress;
      if (selected != null) {
        ownerBloc.add(FetchRequestData(address: Address.parse(selected)));
      }
    }
  }

  Future<void> _openSpawnPillar(BuildContext context) async {
    final PillarsByOwnerBloc pillarsByOwnerBloc = context
        .read<PillarsByOwnerBloc>();
    final String? registeredPillarName = await Navigator.push<String>(
      context,
      MaterialPageRoute<String>(
        builder: (_) => StepperScreen(
          breadcrumbParent: context.l10n.nodes,
          title: context.l10n.spawnPillar,
          stepper: const CreatePillarStepperPage(),
          onStepperNotificationSeeMorePressed:
              widget.onStepperNotificationSeeMorePressed,
        ),
      ),
    );
    if (!mounted) {
      return;
    }
    if (registeredPillarName != null && registeredPillarName.isNotEmpty) {
      _pillarsBloc.add(const InfiniteListRefreshRequested());
      final String? selected = kSelectedAddress;
      if (selected != null) {
        pillarsByOwnerBloc.add(
          FetchRequestData(address: Address.parse(selected)),
        );
      }
      setState(() {
        _activeSubTab = NodesSubTab.pillars;
        _showMyPillarPanel = true;
        _expandedPillarName = registeredPillarName;
        _pendingRegisteredPillarName = registeredPillarName;
        _searchController.clear();
      });
    }
  }

  Future<void> _openSpawnSentinel(BuildContext context) async {
    final bool? spawned = await Navigator.push<bool>(
      context,
      MaterialPageRoute<bool>(
        builder: (_) => StepperScreen(
          breadcrumbParent: context.l10n.nodes,
          title: context.l10n.spawnASentinel,
          stepper: const CreateSentinelStepperPage(),
          onStepperNotificationSeeMorePressed:
              widget.onStepperNotificationSeeMorePressed,
        ),
      ),
    );
    if (!mounted) {
      return;
    }
    if (spawned ?? false) {
      _sentinelsBloc.add(const InfiniteListRefreshRequested());
      final String? selected = kSelectedAddress;
      if (selected != null) {
        _sentinelsByOwnerBloc.add(
          FetchRequestData(address: Address.parse(selected)),
        );
      }
    }
  }

  Future<void> _showRewardsModal(
    BuildContext context, {
    required bool isSentinel,
  }) async {
    final PillarRewardsHistoryBloc? pillarRewardsBloc = isSentinel
        ? null
        : context.read<PillarRewardsHistoryBloc>();
    final SentinelRewardsHistoryBloc? sentinelRewardsBloc = isSentinel
        ? context.read<SentinelRewardsHistoryBloc>()
        : null;

    await showSyriusBlurredDialog<void>(
      context: context,
      maxWidth: 620,
      builder: (BuildContext dialogContext) {
        final SyriusThemeTokens tokens = dialogContext.syriusTheme;
        final Widget chartBody = isSentinel
            ? BlocProvider<SentinelRewardsHistoryBloc>.value(
                value: sentinelRewardsBloc!,
                child:
                    BlocBuilder<
                      SentinelRewardsHistoryBloc,
                      FetchState<RewardHistoryList>
                    >(
                      builder:
                          (
                            BuildContext ctx,
                            FetchState<RewardHistoryList> state,
                          ) => _buildRewardsStateBody(
                            ctx,
                            state,
                            includeQsr: true,
                          ),
                    ),
              )
            : BlocProvider<PillarRewardsHistoryBloc>.value(
                value: pillarRewardsBloc!,
                child:
                    BlocBuilder<
                      PillarRewardsHistoryBloc,
                      FetchState<RewardHistoryList>
                    >(
                      builder:
                          (
                            BuildContext ctx,
                            FetchState<RewardHistoryList> state,
                          ) => _buildRewardsStateBody(
                            ctx,
                            state,
                            includeQsr: false,
                          ),
                    ),
              );

        return SyriusModalShell(
          title: isSentinel
              ? dialogContext.l10n.sentinelRewardsTitle
              : dialogContext.l10n.pillarRewardsTitle,
          headerTrailing: IconButton(
            iconSize: 16,
            splashRadius: 15,
            color: tokens.textMuted,
            tooltip: dialogContext.l10n.refresh,
            onPressed: () {
              final String? addr = kSelectedAddress;
              if (addr == null) {
                return;
              }
              if (isSentinel) {
                sentinelRewardsBloc!.add(
                  FetchRequestData(address: Address.parse(addr)),
                );
              } else {
                pillarRewardsBloc!.add(
                  FetchRequestData(address: Address.parse(addr)),
                );
              }
            },
            icon: const Icon(Icons.refresh_rounded),
          ),
          child: SizedBox(height: 280, child: chartBody),
        );
      },
    );
  }

  Widget _buildRewardsStateBody(
    BuildContext context,
    FetchState<RewardHistoryList> state, {
    required bool includeQsr,
  }) {
    return switch (state) {
      FetchInitial<RewardHistoryList>() => const SyriusLoadingWidget(),
      FetchFailure<RewardHistoryList>()
          when state.exception is NoRewardsLastWeekException =>
        SyriusEmptyState(message: context.l10n.noneYet, compact: true),
      FetchFailure<RewardHistoryList>() => SyriusErrorWidget(state.exception),
      FetchPopulated<RewardHistoryList>() when state.data.list.isEmpty =>
        SyriusEmptyState(message: context.l10n.noneYet, compact: true),
      FetchPopulated<RewardHistoryList>() => _NodeRewardsChart(
        rewardsHistoryList: state.data,
        includeQsr: includeQsr,
      ),
    };
  }

  static String _formatRaw(BigInt raw, int decimals) {
    final String s = raw.addDecimals(decimals);
    final double? n = double.tryParse(s);
    return n != null ? _amountFormat.format(n) : s;
  }

  static String _formatCooldown(BuildContext context, int seconds) {
    final int days = seconds ~/ 86400;
    final int hours = (seconds % 86400) ~/ 3600;
    if (days > 0) {
      return context.l10n.inDaysAndHours(days, hours);
    }
    return context.l10n.inHours(hours > 0 ? hours : 1);
  }

  static String _formatAge(BuildContext context, int timestampSec) {
    final int diff =
        (DateTime.now().millisecondsSinceEpoch ~/ 1000) - timestampSec;
    final int days = diff ~/ 86400;
    if (days >= 365) {
      return context.l10n.yearsAgo(days ~/ 365);
    }
    if (days >= 30) {
      return context.l10n.monthsAgo(days ~/ 30);
    }
    return context.l10n.daysAgo(days > 0 ? days : 1);
  }

  static String _shorten(String address) {
    if (address.length <= 14) {
      return address;
    }
    return '${address.substring(0, 6)}...'
        '${address.substring(address.length - 4)}';
  }

  void _retryPillarRewards(BuildContext context) {
    final String? address = kSelectedAddress;
    if (address == null || address.isEmpty) {
      return;
    }
    _uncollectedPillarBloc.add(
      FetchRequestData(address: Address.parse(address)),
    );
  }

  void _retrySentinelRewards(BuildContext context) {
    final String? address = kSelectedAddress;
    if (address == null || address.isEmpty) {
      return;
    }
    _uncollectedSentinelBloc.add(
      FetchRequestData(address: Address.parse(address)),
    );
  }

  List<Widget> _buildUncollectedRewardsControls(
    BuildContext context,
    SyriusThemeTokens tokens,
    AppUiPreferencesNotifier uiPrefs, {
    required FiatPriceService? fiatService,
    required FetchState<UncollectedReward> rewardState,
    required bool includeQsr,
    required VoidCallback onCollect,
    required VoidCallback onRetry,
  }) {
    if (rewardState is FetchFailure<UncollectedReward>) {
      return <Widget>[
        Tooltip(
          message: rewardState.exception.toString(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                context.l10n.toCollect.toUpperCase(),
                style: tokens.microLabelStyle(),
              ),
              const SizedBox(height: 5),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(
                    Icons.error_outline_rounded,
                    size: 15,
                    color: tokens.error,
                  ),
                  const SizedBox(width: 6),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 180),
                    child: Text(
                      context.l10n.somethingWentWrong,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: tokens.error,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(width: 14),
        SyriusPillButton(
          label: context.l10n.retry,
          icon: Icons.refresh_rounded,
          compact: true,
          onPressed: onRetry,
        ),
      ];
    }

    final bool isPopulated = rewardState is FetchPopulated<UncollectedReward>;
    final BigInt znnAmt = isPopulated
        ? rewardState.data.znnAmount
        : BigInt.zero;
    final BigInt qsrAmt = isPopulated
        ? rewardState.data.qsrAmount
        : BigInt.zero;
    final bool canCollect =
        isPopulated &&
        (znnAmt > BigInt.zero || (includeQsr && qsrAmt > BigInt.zero));

    final Widget metricWidget;
    if (!isPopulated) {
      metricWidget = SyriusMetricBlock(
        label: context.l10n.toCollect,
        value: '—',
        valueSuffix: includeQsr ? 'ZNN · QSR' : kZnnCoin.symbol,
        suffixColor: tokens.textMuted,
      );
    } else if (includeQsr) {
      final String znnStr = uiPrefs.hideBalances
          ? '••••'
          : _formatRaw(znnAmt, kZnnCoin.decimals);
      final String qsrStr = uiPrefs.hideBalances
          ? '••••'
          : _formatRaw(qsrAmt, kQsrCoin.decimals);
      final double? dualUsd =
          uiPrefs.showFiatValues &&
              fiatService != null &&
              (znnAmt > BigInt.zero || qsrAmt > BigInt.zero)
          ? fiatService.totalDualCoinUsd(znnRaw: znnAmt, qsrRaw: qsrAmt)
          : null;
      final String? dualFiatText =
          uiPrefs.showFiatValues &&
              fiatService != null &&
              (znnAmt > BigInt.zero || qsrAmt > BigInt.zero)
          ? (uiPrefs.hideBalances
                ? FiatPriceService.formatUsd(0, approximate: true, hidden: true)
                : dualUsd != null
                ? FiatPriceService.formatUsd(dualUsd, approximate: true)
                : null)
          : null;
      metricWidget = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            context.l10n.toCollect.toUpperCase(),
            style: tokens.microLabelStyle(),
          ),
          const SizedBox(height: 5),
          Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: <Widget>[
              Text(
                znnStr,
                style: tokens.monoStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                  color: tokens.textPrimary,
                ),
              ),
              const SizedBox(width: 4),
              Text(
                kZnnCoin.symbol,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: tokens.znnInk,
                ),
              ),
              Text(
                ' · $qsrStr ',
                style: tokens.monoStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w500,
                  color: tokens.textSecondary,
                ),
              ),
              Text(
                kQsrCoin.symbol,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: tokens.qsrInk,
                ),
              ),
              if (dualFiatText != null) ...<Widget>[
                const SizedBox(width: 8),
                Text(
                  dualFiatText,
                  style: tokens.monoStyle(
                    fontSize: 12,
                    color: tokens.textMuted,
                  ),
                ),
              ],
            ],
          ),
        ],
      );
    } else {
      final String? znnFiat =
          uiPrefs.showFiatValues && fiatService != null && znnAmt > BigInt.zero
          ? fiatService.formatTokenUsd(
              tokenStandard: kZnnCoin.tokenStandard,
              rawAmount: znnAmt,
              decimals: kZnnCoin.decimals,
              approximate: true,
              hidden: uiPrefs.hideBalances,
            )
          : null;
      metricWidget = SyriusMetricBlock(
        label: context.l10n.toCollect,
        value: uiPrefs.hideBalances
            ? '••••'
            : _formatRaw(znnAmt, kZnnCoin.decimals),
        valueSuffix: kZnnCoin.symbol,
        suffixColor: tokens.znnInk,
        secondaryText: znnFiat,
        dimValue: znnAmt == BigInt.zero && !uiPrefs.hideBalances,
      );
    }

    return <Widget>[
      metricWidget,
      const SizedBox(width: 16),
      SyriusPillButton(
        label: context.l10n.collect,
        isLoading: _collecting,
        onPressed: canCollect ? onCollect : null,
      ),
    ];
  }
}

class _NodeRewardsChart extends StatelessWidget {
  const _NodeRewardsChart({
    required this.rewardsHistoryList,
    required this.includeQsr,
  });

  final RewardHistoryList rewardsHistoryList;
  final bool includeQsr;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final ThemeData baseTheme = Theme.of(context);
    final List<RewardHistoryEntry> ordered = rewardsHistoryList.list.reversed
        .toList();

    BigInt maxZnn = ordered.first.znnAmount;
    BigInt maxQsr = ordered.first.qsrAmount;
    for (final RewardHistoryEntry e in ordered) {
      if (e.znnAmount > maxZnn) {
        maxZnn = e.znnAmount;
      }
      if (e.qsrAmount > maxQsr) {
        maxQsr = e.qsrAmount;
      }
    }
    final num maxZnnNum = maxZnn.addDecimals(coinDecimals).toNum();
    final num maxQsrNum = includeQsr
        ? maxQsr.addDecimals(coinDecimals).toNum()
        : 0;
    final num maxVal = math.max(maxZnnNum, maxQsrNum);
    final TextStyle axisStyle = tokens.monoStyle(
      fontSize: 11,
      color: tokens.textMuted,
    );

    return Theme(
      data: baseTheme.copyWith(
        colorScheme: baseTheme.colorScheme.copyWith(
          surface: tokens.surfaceElevated,
        ),
        textTheme: baseTheme.textTheme.copyWith(titleSmall: axisStyle),
      ),
      child: DefaultTextStyle(
        style: axisStyle,
        child: StandardChart(
          maxY: maxVal < 1.0 ? maxVal.toDouble() : maxVal.ceilToDouble(),
          lineBarsData: <LineChartBarData>[
            StandardLineChartBarData(
              color: tokens.znnInk,
              spots: List<FlSpot>.generate(
                ordered.length,
                (int index) => FlSpot(
                  index.toDouble(),
                  ordered[index].znnAmount
                      .addDecimals(coinDecimals)
                      .toNum()
                      .toDouble(),
                ),
              ),
            ),
            if (includeQsr)
              StandardLineChartBarData(
                color: tokens.qsrInk,
                spots: List<FlSpot>.generate(
                  ordered.length,
                  (int index) => FlSpot(
                    index.toDouble(),
                    ordered[index].qsrAmount
                        .addDecimals(coinDecimals)
                        .toNum()
                        .toDouble(),
                  ),
                ),
              ),
          ],
          lineBarDotSymbol: includeQsr ? '' : kZnnCoin.symbol,
          titlesReferenceDate: DateTime.fromMillisecondsSinceEpoch(
            genesisTimestamp * 1000,
          ).add(Duration(days: ordered.last.epoch + 1)),
        ),
      ),
    );
  }
}

class _UnderlineTabButton extends StatelessWidget {
  const _UnderlineTabButton({
    required this.label,
    required this.count,
    required this.active,
    required this.onTap,
  });

  final String label;
  final int count;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return Semantics(
      button: true,
      selected: active,
      label: label,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(6),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 14),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  width: 2,
                  color: active ? tokens.znnGreen : Colors.transparent,
                ),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                    color: active ? tokens.textPrimary : tokens.textSecondary,
                  ),
                ),
                const SizedBox(width: 7),
                Text(
                  '$count',
                  style: tokens.monoStyle(
                    fontSize: 12,
                    color: tokens.textMuted,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
