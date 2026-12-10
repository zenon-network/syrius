import 'dart:async';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Redesigned Staking workspace with top summary metrics, inline stake drawer,
/// and clean stakes table (Screens 13–15).
class StakingTabChild extends StatefulWidget {
  /// Creates a [StakingTabChild].
  const StakingTabChild({super.key});

  @override
  State<StakingTabChild> createState() => _StakingTabChildState();
}

class _StakingTabChildState extends State<StakingTabChild> {
  static final NumberFormat _amountFormat = NumberFormat('#,##0.####');
  static final DateFormat _unlockDateFormat = DateFormat('d MMM yyyy');

  late final StakesBloc _stakesBloc;
  late final UncollectedStakingRewardsBloc _uncollectedBloc;
  late final SendTransactionBloc _sendTransactionBloc;

  SelectedAddressNotifier? _addressNotifier;
  AppUiPreferencesNotifier? _uiPrefsNotifier;
  FiatPriceService? _fiatPriceService;
  bool _fiatPollingAcquired = false;
  String? _lastAddress;

  bool _showCreateDrawer = false;
  int _selectedMonths = 6;
  final TextEditingController _amountController = TextEditingController();
  bool _submittingStake = false;
  bool _collecting = false;
  bool _flashNewestRow = false;
  Timer? _flashTimer;

  @override
  void initState() {
    super.initState();
    _lastAddress = kSelectedAddress;
    final Address address = Address.parse(kSelectedAddress!);
    _stakesBloc = StakesBloc(zenon: zenon!)
      ..add(InfiniteListRequested(address: address));
    _uncollectedBloc = UncollectedStakingRewardsBloc(zenon: zenon!)
      ..add(FetchRequestData(address: address));
    _sendTransactionBloc = SendTransactionBloc();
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
    final Address address = Address.parse(nextAddress);
    _stakesBloc.add(InfiniteListRefreshRequested(address: address));
    _uncollectedBloc.add(FetchRequestData(address: address));
    try {
      context.read<StakingRewardsHistoryBloc>().add(
        FetchRequestData(address: address),
      );
    } on ProviderNotFoundException {
      // Optional ancestor bloc in standalone widget tests.
    }
    setState(() {
      _showCreateDrawer = false;
      _amountController.clear();
      _flashNewestRow = false;
    });
  }

  @override
  void dispose() {
    _flashTimer?.cancel();
    _addressNotifier?.removeListener(_onSelectedAddressChanged);
    _uiPrefsNotifier?.removeListener(_syncFiatPolling);
    _releaseFiatPolling();
    _amountController.dispose();
    unawaited(_stakesBloc.close());
    unawaited(_uncollectedBloc.close());
    unawaited(_sendTransactionBloc.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MultiBlocProvider(
      providers: <SingleChildWidget>[
        BlocProvider<StakesBloc>.value(value: _stakesBloc),
        BlocProvider<UncollectedStakingRewardsBloc>.value(
          value: _uncollectedBloc,
        ),
        BlocProvider<SendTransactionBloc>.value(value: _sendTransactionBloc),
      ],
      child: Builder(builder: _buildView),
    );
  }

  Widget _buildView(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final AppUiPreferencesNotifier uiPrefs = context
        .watch<AppUiPreferencesNotifier>();
    final FiatPriceService? fiatService = _watchFiatService(context);

    return BlocListener<SendTransactionBloc, SendTransactionState>(
      listenWhen: (SendTransactionState prev, SendTransactionState curr) =>
          prev.status != curr.status,
      listener: (BuildContext context, SendTransactionState state) {
        if (state.status == SendTransactionStatus.success) {
          _flashTimer?.cancel();
          setState(() {
            _submittingStake = false;
            _amountController.clear();
            _showCreateDrawer = false;
            _flashNewestRow = true;
          });
          _flashTimer = Timer(const Duration(milliseconds: 1200), () {
            if (mounted) {
              setState(() => _flashNewestRow = false);
            }
          });
          final Address addr = Address.parse(kSelectedAddress!);
          _stakesBloc.add(InfiniteListRefreshRequested(address: addr));
          if (sl.isRegistered<MultipleBalanceBloc>()) {
            sl<MultipleBalanceBloc>().add(
              MultipleBalanceFetch(
                addresses: kDefaultAddressList.whereType<String>().toList(),
              ),
            );
          }
        } else if (state.status == SendTransactionStatus.failure) {
          setState(() {
            _submittingStake = false;
          });
          if (state.error != null) {
            unawaited(
              NotificationUtils.sendNotificationError(
                state.error!,
                context.l10n.errorWhileGeneratingStake,
              ),
            );
          }
        }
      },
      child: BlocBuilder<StakesBloc, InfiniteListState<StakeEntry>>(
        builder:
            (BuildContext context, InfiniteListState<StakeEntry> stakesState) {
              final List<StakeEntry> stakes =
                  stakesState.data ?? const <StakeEntry>[];
              final FetchState<RewardHistoryList> historyState = context
                  .watch<StakingRewardsHistoryBloc>()
                  .state;
              final bool hasRewardsHistory =
                  historyState is FetchPopulated<RewardHistoryList> &&
                  historyState.data.list.isNotEmpty;
              final bool isCompletelyEmpty =
                  stakesState.status == InfiniteListStatus.success &&
                  stakes.isEmpty &&
                  !hasRewardsHistory;

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  _buildSummaryBar(
                    context,
                    tokens,
                    uiPrefs,
                    fiatService: fiatService,
                    stakesState: stakesState,
                    historyState: historyState,
                    showRewardsButton: !isCompletelyEmpty,
                  ),
                  AnimatedSize(
                    duration: const Duration(milliseconds: 320),
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.topCenter,
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 280),
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      transitionBuilder:
                          (Widget child, Animation<double> animation) {
                            return FadeTransition(
                              opacity: animation,
                              child: SlideTransition(
                                position: Tween<Offset>(
                                  begin: const Offset(0, 0.06),
                                  end: Offset.zero,
                                ).animate(animation),
                                child: child,
                              ),
                            );
                          },
                      child: _showCreateDrawer
                          ? Padding(
                              key: const ValueKey<String>('stake_drawer_open'),
                              padding: const EdgeInsets.only(top: 12),
                              child: _buildCreateStakePanel(
                                context,
                                tokens,
                                uiPrefs,
                              ),
                            )
                          : const SizedBox.shrink(
                              key: ValueKey<String>('stake_drawer_closed'),
                            ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Expanded(
                    child: _buildStakesTableCard(
                      context,
                      tokens,
                      uiPrefs,
                      stakesState,
                    ),
                  ),
                  if (isCompletelyEmpty) ...<Widget>[
                    const SizedBox(height: 12),
                    _buildEmptyRewardsStrip(context, tokens),
                  ],
                ],
              );
            },
      ),
    );
  }

  Widget _buildSummaryBar(
    BuildContext context,
    SyriusThemeTokens tokens,
    AppUiPreferencesNotifier uiPrefs, {
    required FiatPriceService? fiatService,
    required InfiniteListState<StakeEntry> stakesState,
    required FetchState<RewardHistoryList> historyState,
    required bool showRewardsButton,
  }) {
    final List<StakeEntry> stakes = stakesState.data ?? const <StakeEntry>[];
    BigInt loadedStaked = BigInt.zero;
    for (final StakeEntry entry in stakes) {
      loadedStaked += entry.amount;
    }
    final BigInt totalStaked = _stakesBloc.totalStakedAmount ?? loadedStaked;

    final FetchState<UncollectedReward> uncollectedState = context
        .watch<UncollectedStakingRewardsBloc>()
        .state;
    final BigInt uncollectedQsr =
        uncollectedState is FetchPopulated<UncollectedReward>
        ? uncollectedState.data.qsrAmount
        : BigInt.zero;

    BigInt last7DaysQsr = BigInt.zero;
    if (historyState is FetchPopulated<RewardHistoryList>) {
      for (final RewardHistoryEntry h in historyState.data.list.take(7)) {
        last7DaysQsr += h.qsrAmount;
      }
    }

    final bool stakedZero = totalStaked == BigInt.zero;
    final bool collectZero = uncollectedQsr == BigInt.zero;

    final String stakedStr = uiPrefs.hideBalances
        ? '••••'
        : _formatRaw(totalStaked, kZnnCoin.decimals);
    final String collectStr = uiPrefs.hideBalances
        ? '••••'
        : _formatRaw(uncollectedQsr, kQsrCoin.decimals);
    final String recentStr = uiPrefs.hideBalances
        ? '••••'
        : '+ ${_formatRaw(last7DaysQsr, kQsrCoin.decimals)}';

    final String? stakedFiat =
        uiPrefs.showFiatValues && fiatService != null && !stakedZero
        ? fiatService.formatTokenUsd(
            tokenStandard: kZnnCoin.tokenStandard,
            rawAmount: totalStaked,
            decimals: kZnnCoin.decimals,
            approximate: true,
            hidden: uiPrefs.hideBalances,
          )
        : null;
    final String? collectFiat =
        uiPrefs.showFiatValues && fiatService != null && !collectZero
        ? fiatService.formatTokenUsd(
            tokenStandard: kQsrCoin.tokenStandard,
            rawAmount: uncollectedQsr,
            decimals: kQsrCoin.decimals,
            approximate: true,
            hidden: uiPrefs.hideBalances,
          )
        : null;

    return SyriusCard(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      child: Row(
        children: <Widget>[
          _StripMetric(
            label: context.l10n.staked,
            value: stakedStr,
            valueSuffix: kZnnCoin.symbol,
            suffixColor: stakedZero ? tokens.textSecondary : tokens.znnInk,
            secondaryText: stakedFiat,
            dimmed: stakedZero && !uiPrefs.hideBalances,
          ),
          const SizedBox(width: 28),
          _StripMetric(
            label: context.l10n.toCollect,
            value: collectStr,
            valueSuffix: kQsrCoin.symbol,
            suffixColor: collectZero ? tokens.textSecondary : tokens.qsrInk,
            secondaryText: collectFiat,
            dimmed: collectZero && !uiPrefs.hideBalances,
          ),
          if (last7DaysQsr > BigInt.zero) ...<Widget>[
            const SizedBox(width: 28),
            _StripMetric(
              label: context.l10n.lastSevenDays,
              value: recentStr,
              valueSuffix: kQsrCoin.symbol,
              suffixColor: tokens.textSecondary,
              dimmed: true,
            ),
          ],
          if (uncollectedQsr > BigInt.zero) ...<Widget>[
            const SizedBox(width: 18),
            SyriusPillButton(
              label: context.l10n.collect,
              isLoading: _collecting,
              onPressed: _collecting
                  ? null
                  : () => unawaited(_collectStakingRewards(context)),
            ),
          ],
          const Spacer(),
          if (showRewardsButton) ...<Widget>[
            SyriusGhostButton(
              label: context.l10n.rewards,
              icon: Icons.bar_chart_rounded,
              onPressed: () => _showRewardsHistoryModal(context),
            ),
            const SizedBox(width: 10),
          ],
          if (_showCreateDrawer)
            SyriusPillButton(
              label: context.l10n.close,
              icon: Icons.close_rounded,
              height: 38,
              onPressed: () => setState(() => _showCreateDrawer = false),
            )
          else
            SyriusGradientButton(
              label: context.l10n.stake,
              icon: Icons.add_rounded,
              height: 38,
              onPressed: () => setState(() => _showCreateDrawer = true),
            ),
        ],
      ),
    );
  }

  Widget _buildEmptyRewardsStrip(
    BuildContext context,
    SyriusThemeTokens tokens,
  ) {
    return SyriusCard(
      child: InkWell(
        onTap: () => _showRewardsHistoryModal(context),
        child: SyriusInlineEmptyStrip(
          leadingTitle: context.l10n.rewards,
          message: context.l10n.noneYet,
        ),
      ),
    );
  }

  Widget _buildCreateStakePanel(
    BuildContext context,
    SyriusThemeTokens tokens,
    AppUiPreferencesNotifier uiPrefs,
  ) {
    final MultipleBalanceState balState = context
        .watch<MultipleBalanceBloc>()
        .state;
    final BigInt availableZnn =
        balState.data?[kSelectedAddress]?.getBalance(kZnnCoin.tokenStandard) ??
        BigInt.zero;
    final String amountText = _amountController.text.trim();
    final String? amountError = amountText.isNotEmpty
        ? InputValidators.correctValue(
            amountText,
            availableZnn,
            kZnnCoin.decimals,
            stakeMinZnnAmount,
            canBeEqualToMin: true,
            l10n: context.l10n,
          )
        : null;
    final bool valid = amountText.isNotEmpty && amountError == null;
    final List<int> durationChoices = buildValidStakeDurations()
        .map((Duration duration) => duration.inSeconds ~/ stakeTimeUnitSec)
        .toList();
    final int selectedMonths = durationChoices.contains(_selectedMonths)
        ? _selectedMonths
        : durationChoices.first;
    final DateTime unlockDate = DateTime.now().add(
      Duration(seconds: stakeDurationForMonths(selectedMonths)),
    );

    final Widget durationColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          context.l10n.duration.toUpperCase(),
          style: tokens.microLabelStyle(),
        ),
        const SizedBox(height: 8),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SyriusSegmentedControl<int>(
            compact: true,
            selected: selectedMonths,
            onChanged: (int m) => setState(() => _selectedMonths = m),
            options: durationChoices
                .map(
                  (int m) => SyriusSegmentOption<int>(
                    value: m,
                    label: m == durationChoices.last
                        ? context.l10n.monthsCount(m)
                        : '$m',
                  ),
                )
                .toList(),
          ),
        ),
      ],
    );

    final Widget amountColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          context.l10n.amount.toUpperCase(),
          style: tokens.microLabelStyle(),
        ),
        const SizedBox(height: 8),
        TextField(
          key: const Key('create_stake_amount_field'),
          controller: _amountController,
          onChanged: (_) => setState(() {}),
          inputFormatters: FormatUtils.getAmountTextInputFormatters(
            _amountController.text,
          ),
          style: tokens.monoStyle(fontSize: 16, color: tokens.textPrimary),
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: tokens.surfaceElevated,
            hintText: '100',
            hintStyle: TextStyle(fontSize: 14, color: tokens.textMuted),
            errorText: amountError,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 11,
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: tokens.border),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: tokens.borderStrong),
            ),
            suffixIcon: Padding(
              padding: const EdgeInsets.only(right: 10),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  InkWell(
                    onTap: availableZnn > BigInt.zero
                        ? () {
                            final String currentText =
                                _amountController.text.trim();
                            BigInt? currentAmount;
                            if (currentText.isNotEmpty) {
                              final List<String> parts = currentText.split('.');
                              final bool validFormat =
                                  parts.length <= 2 &&
                                  (parts.length == 1 ||
                                      parts[1].length <= kZnnCoin.decimals);
                              if (validFormat) {
                                try {
                                  currentAmount = currentText.extractDecimals(
                                    kZnnCoin.decimals,
                                  );
                                } on Object {
                                  currentAmount = null;
                                }
                              }
                            }
                            final String? nextText = resolveMaxAmountText(
                              maxBalance: availableZnn,
                              decimals: kZnnCoin.decimals,
                              currentAmount: currentAmount,
                            );
                            if (nextText != null) {
                              setState(() {
                                _amountController.text = nextText;
                              });
                            }
                          }
                        : null,
                    child: Text(
                      context.l10n.max,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: tokens.znnGreen,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    context.l10n.ofAmountSymbol(
                      uiPrefs.hideBalances
                          ? '••••'
                          : _formatRaw(availableZnn, kZnnCoin.decimals),
                      kZnnCoin.symbol,
                    ),
                    style: tokens.monoStyle(
                      fontSize: 12,
                      color: tokens.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );

    final Widget unlocksColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          context.l10n.unlocks.toUpperCase(),
          style: tokens.microLabelStyle(),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 42,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              _unlockDateFormat.format(unlockDate),
              style: tokens.monoStyle(
                fontSize: 13.5,
                color: tokens.textPrimary,
              ),
            ),
          ),
        ),
      ],
    );

    final Widget submitButton = KeyedSubtree(
      key: const Key('create_stake_submit_button'),
      child: SyriusGradientButton(
        height: 42,
        isLoading: _submittingStake,
        label: amountText.isNotEmpty
            ? '${context.l10n.stake} $amountText ZNN'
            : context.l10n.stake,
        onPressed: valid && !_submittingStake
            ? () {
                setState(() => _submittingStake = true);
                final AccountBlockTemplate block = zenon!.embedded.stake.stake(
                  stakeDurationForMonths(selectedMonths),
                  amountText.extractDecimals(kZnnCoin.decimals),
                );
                _sendTransactionBloc.add(
                  SendTransactionInitiateFromBlock(
                    block: block,
                    fromAddress: kSelectedAddress!,
                    reasonForGeneratingPlasma: context.l10n.createStake,
                  ),
                );
              }
            : null,
      ),
    );

    return SyriusCard(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          if (constraints.maxWidth >= 980) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: <Widget>[
                Flexible(flex: 5, child: durationColumn),
                const SizedBox(width: 14),
                Expanded(flex: 5, child: amountColumn),
                const SizedBox(width: 14),
                unlocksColumn,
                const SizedBox(width: 14),
                submitButton,
              ],
            );
          }

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Align(alignment: Alignment.centerLeft, child: durationColumn),
              const SizedBox(height: 14),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: <Widget>[
                  Expanded(child: amountColumn),
                  const SizedBox(width: 14),
                  unlocksColumn,
                  const SizedBox(width: 14),
                  submitButton,
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildStakesTableCard(
    BuildContext context,
    SyriusThemeTokens tokens,
    AppUiPreferencesNotifier uiPrefs,
    InfiniteListState<StakeEntry> state,
  ) {
    final List<StakeEntry> stakes = state.data ?? const <StakeEntry>[];
    return SyriusCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 16, 12),
            child: Row(
              children: <Widget>[
                Text(
                  context.l10n.stakes,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: tokens.textPrimary,
                  ),
                ),
                if (stakes.isNotEmpty) ...<Widget>[
                  const SizedBox(width: 8),
                  Text(
                    '${stakes.length}',
                    style: tokens.monoStyle(
                      fontSize: 12,
                      color: tokens.textMuted,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SyriusDivider(),
          Expanded(
            child: switch (state.status) {
              InfiniteListStatus.initial => const SyriusLoadingWidget(),
              InfiniteListStatus.failure when stakes.isEmpty =>
                SyriusErrorWidget(state.error!),
              InfiniteListStatus.failure || InfiniteListStatus.success =>
                stakes.isEmpty
                    ? SyriusEmptyState(message: context.l10n.noneYet)
                    : _buildStakesTable(
                        context,
                        tokens,
                        uiPrefs,
                        stakes,
                        hasReachedMax: state.hasReachedMax,
                        hasLoadMoreError:
                            state.status == InfiniteListStatus.failure,
                      ),
            },
          ),
        ],
      ),
    );
  }

  Widget _buildStakesTable(
    BuildContext context,
    SyriusThemeTokens tokens,
    AppUiPreferencesNotifier uiPrefs,
    List<StakeEntry> stakes, {
    required bool hasReachedMax,
    bool hasLoadMoreError = false,
  }) {
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
          child: Row(
            children: <Widget>[
              Expanded(
                flex: 2,
                child: Text(
                  context.l10n.amount.toUpperCase(),
                  style: tokens.microLabelStyle(),
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  context.l10n.duration.toUpperCase(),
                  style: tokens.microLabelStyle(),
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  context.l10n.started.toUpperCase(),
                  style: tokens.microLabelStyle(),
                ),
              ),
              Expanded(
                flex: 3,
                child: Text(
                  context.l10n.unlocks.toUpperCase(),
                  style: tokens.microLabelStyle(),
                ),
              ),
              const SizedBox(width: 170),
            ],
          ),
        ),
        const SyriusDivider(),
        Expanded(
          child: SyriusPaginatedListView(
            itemCount: stakes.length,
            hasReachedMax: hasReachedMax,
            hasLoadMoreError: hasLoadMoreError,
            isLoadingMore: _stakesBloc.isLoadingMoreListenable,
            dataIdentity: stakes,
            separatorBuilder: (_, _) => const SyriusDivider(),
            onLoadMore: () {
              final String? addr = kSelectedAddress;
              if (addr != null) {
                _stakesBloc.add(
                  InfiniteListMoreRequested(address: Address.parse(addr)),
                );
              }
            },
            itemBuilder: (BuildContext context, int index) {
              final StakeEntry entry = stakes[index];
              final int nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
              final bool unlocked = entry.expirationTimestamp <= nowSec;
              final int durationMonths =
                  ((entry.expirationTimestamp - entry.startTimestamp) ~/
                          (30 * 86400))
                      .clamp(1, 12);
              final String amt = uiPrefs.hideBalances
                  ? '•••• ZNN'
                  : '${_formatRaw(entry.amount, kZnnCoin.decimals)} ZNN';
              final bool highlightRow = _flashNewestRow && index == 0;

              return AnimatedContainer(
                duration: const Duration(milliseconds: 600),
                color: highlightRow
                    ? tokens.znnGreen.withValues(alpha: 0.14)
                    : Colors.transparent,
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 12,
                ),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      flex: 2,
                      child: Text(
                        amt,
                        style: tokens.monoStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                          color: tokens.textPrimary,
                        ),
                      ),
                    ),
                    Expanded(
                      flex: 2,
                      child: Text(
                        context.l10n.monthsCount(durationMonths),
                        style: TextStyle(
                          fontSize: 13,
                          color: tokens.textPrimary,
                        ),
                      ),
                    ),
                    Expanded(
                      flex: 2,
                      child: Text(
                        _formatAge(context, entry.startTimestamp),
                        style: TextStyle(
                          fontSize: 13,
                          color: tokens.textSecondary,
                        ),
                      ),
                    ),
                    Expanded(
                      flex: 3,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: unlocked
                            ? SyriusStatusBadge(
                                label: context.l10n.unlocked,
                                tone: SyriusBadgeTone.success,
                                icon: Icons.check_rounded,
                              )
                            : SyriusStatusBadge(
                                label: _formatRemaining(
                                  context,
                                  entry.expirationTimestamp - nowSec,
                                ),
                                tone: SyriusBadgeTone.info,
                                icon: Icons.schedule_rounded,
                              ),
                      ),
                    ),
                    SizedBox(
                      width: 170,
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: unlocked
                            ? CancelStakeButton(
                                stakeHash: entry.id,
                                onCancelled: () => _stakesBloc.add(
                                  InfiniteListRefreshRequested(
                                    address: Address.parse(kSelectedAddress!),
                                  ),
                                ),
                              )
                            : SyriusPillButton(
                                label: context.l10n.cancel,
                                compact: true,
                                onPressed: null,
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

  Future<void> _collectStakingRewards(BuildContext context) async {
    final String? address = kSelectedAddress;
    if (_collecting || address == null) {
      return;
    }
    setState(() => _collecting = true);
    final SendTransactionBloc collectBloc = SendTransactionBloc();
    final String reason = context.l10n.collectStakingRewards;
    try {
      final Future<SendTransactionState> resultFuture = collectBloc.stream
          .firstWhere(
            (SendTransactionState s) =>
                s.status == SendTransactionStatus.success ||
                s.status == SendTransactionStatus.failure,
          );
      collectBloc.add(
        SendTransactionInitiateFromBlock(
          block: zenon!.embedded.stake.collectReward(),
          fromAddress: address,
          reasonForGeneratingPlasma: reason,
        ),
      );
      final SendTransactionState result = await resultFuture;
      if (result.status == SendTransactionStatus.failure) {
        if (result.error != null) {
          await NotificationUtils.sendNotificationError(result.error!, reason);
        }
      } else if (mounted && context.mounted) {
        final Address addr = Address.parse(address);
        _uncollectedBloc.add(FetchRequestData(address: addr));
        context.read<StakingRewardsHistoryBloc>().add(
          FetchRequestData(address: addr),
        );
        if (sl.isRegistered<MultipleBalanceBloc>()) {
          sl<MultipleBalanceBloc>().add(
            MultipleBalanceFetch(
              addresses: kDefaultAddressList.whereType<String>().toList(),
            ),
          );
        }
      }
    } finally {
      await collectBloc.close();
      if (mounted) {
        setState(() => _collecting = false);
      }
    }
  }

  Future<void> _showRewardsHistoryModal(BuildContext context) async {
    final StakingRewardsHistoryBloc rewardsBloc = context
        .read<StakingRewardsHistoryBloc>();
    await showSyriusBlurredDialog<void>(
      context: context,
      maxWidth: 620,
      builder: (BuildContext dialogContext) {
        final SyriusThemeTokens tokens = dialogContext.syriusTheme;
        return BlocProvider<StakingRewardsHistoryBloc>.value(
          value: rewardsBloc,
          child: SyriusModalShell(
            title: dialogContext.l10n.stakingRewardsTitle,
            headerTrailing: IconButton(
              iconSize: 16,
              splashRadius: 15,
              color: tokens.textMuted,
              tooltip: dialogContext.l10n.refresh,
              onPressed: () {
                final String? addr = kSelectedAddress;
                if (addr != null) {
                  rewardsBloc.add(
                    FetchRequestData(address: Address.parse(addr)),
                  );
                }
              },
              icon: const Icon(Icons.refresh_rounded),
            ),
            child: SizedBox(
              height: 280,
              child:
                  BlocBuilder<
                    StakingRewardsHistoryBloc,
                    FetchState<RewardHistoryList>
                  >(
                    builder:
                        (
                          BuildContext ctx,
                          FetchState<RewardHistoryList> state,
                        ) {
                          return switch (state) {
                            FetchInitial<RewardHistoryList>() =>
                              const SyriusLoadingWidget(),
                            FetchFailure<RewardHistoryList>()
                                when state.exception
                                    is NoRewardsLastWeekException =>
                              SyriusEmptyState(
                                message: ctx.l10n.noneYet,
                                compact: true,
                              ),
                            FetchFailure<RewardHistoryList>() =>
                              SyriusErrorWidget(state.exception),
                            FetchPopulated<RewardHistoryList>()
                                when state.data.list.isEmpty =>
                              SyriusEmptyState(
                                message: ctx.l10n.noneYet,
                                compact: true,
                              ),
                            FetchPopulated<RewardHistoryList>() =>
                              _StakingRewardsChart(
                                rewardsHistoryList: state.data,
                              ),
                          };
                        },
                  ),
            ),
          ),
        );
      },
    );
  }

  static String _formatRaw(BigInt raw, int decimals) {
    final String s = raw.addDecimals(decimals);
    final double? n = double.tryParse(s);
    return n != null ? _amountFormat.format(n) : s;
  }

  static String _formatAge(BuildContext context, int timestampSec) {
    final int diff =
        (DateTime.now().millisecondsSinceEpoch ~/ 1000) - timestampSec;
    if (diff < 3600) {
      return context.l10n.minutesAgo((diff ~/ 60).clamp(1, 59));
    }
    if (diff < 86400) {
      return context.l10n.hoursAgo(diff ~/ 3600);
    }
    final int days = diff ~/ 86400;
    if (days >= 30) {
      return context.l10n.monthsAgo(days ~/ 30);
    }
    return context.l10n.daysAgo(days > 0 ? days : 1);
  }

  static String _formatRemaining(BuildContext context, int seconds) {
    final int days = seconds ~/ 86400;
    final int months = days ~/ 30;
    final int remDays = days % 30;
    if (months > 0) {
      return context.l10n.monthsAndDaysCount(months, remDays);
    }
    if (days > 0) {
      return context.l10n.daysShortCount(days);
    }
    final int hours = (seconds ~/ 3600).clamp(1, 23);
    return context.l10n.hoursCount(hours);
  }
}

class _StripMetric extends StatelessWidget {
  const _StripMetric({
    required this.label,
    required this.value,
    required this.valueSuffix,
    required this.suffixColor,
    this.secondaryText,
    this.dimmed = false,
  });

  final String label;
  final String value;
  final String valueSuffix;
  final Color suffixColor;
  final String? secondaryText;
  final bool dimmed;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(label.toUpperCase(), style: tokens.microLabelStyle()),
        const SizedBox(height: 5),
        Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: <Widget>[
            Text(
              value,
              style: tokens.monoStyle(
                fontSize: 17,
                fontWeight: FontWeight.w600,
                color: dimmed ? tokens.textSecondary : tokens.textPrimary,
              ),
            ),
            const SizedBox(width: 5),
            Text(
              valueSuffix,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: suffixColor,
              ),
            ),
            if (secondaryText != null) ...<Widget>[
              const SizedBox(width: 8),
              Text(
                secondaryText!,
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
  }
}

class _StakingRewardsChart extends StatelessWidget {
  const _StakingRewardsChart({required this.rewardsHistoryList});

  final RewardHistoryList rewardsHistoryList;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final ThemeData baseTheme = Theme.of(context);
    final List<RewardHistoryEntry> ordered = rewardsHistoryList.list.reversed
        .toList();
    BigInt maxRaw = ordered.first.qsrAmount;
    for (final RewardHistoryEntry entry in ordered) {
      if (entry.qsrAmount > maxRaw) {
        maxRaw = entry.qsrAmount;
      }
    }
    final num maxVal = maxRaw.addDecimals(coinDecimals).toNum();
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
          lineBarDotSymbol: kQsrCoin.symbol,
          titlesReferenceDate:
              DateTime.fromMillisecondsSinceEpoch(genesisTimestamp * 1000).add(
                Duration(days: ordered.last.epoch + 1),
              ),
        ),
      ),
    );
  }
}
