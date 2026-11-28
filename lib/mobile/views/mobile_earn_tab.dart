import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import 'package:provider/single_child_widget.dart';
import 'package:zenon_syrius_wallet_flutter/chains/chains.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Segments available inside [MobileEarnTab].
enum MobileEarnSection {
  /// ZNN Staking & QSR rewards collection (Desktop Screens 13–15).
  staking,

  /// Pillar delegation & ZNN rewards collection (Desktop Screens 16–17).
  pillars,

  /// QSR Plasma fusing & cancellation (Desktop Screens 21–22).
  plasma,
}

/// Mobile adaptation of the Syrius Staking, Pillars Delegation, and Plasma
/// workspaces using the exact Syrius redesign components.
class MobileEarnTab extends StatefulWidget {
  /// Creates a [MobileEarnTab].
  const MobileEarnTab({
    required this.network,
    this.initialSection = MobileEarnSection.staking,
    super.key,
  });

  /// Active network context.
  final WalletNetwork network;

  /// Initial segment to display.
  final MobileEarnSection initialSection;

  @override
  State<MobileEarnTab> createState() => _MobileEarnTabState();
}

class _MobileEarnTabState extends State<MobileEarnTab> {
  late MobileEarnSection _section = widget.initialSection;

  @override
  void didUpdateWidget(covariant MobileEarnTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialSection != widget.initialSection) {
      _section = widget.initialSection;
    }
  }

  @override
  Widget build(BuildContext context) {
    final Address? address =
        kSelectedAddress != null && kSelectedAddress!.isNotEmpty
        ? Address.parse(kSelectedAddress!)
        : null;

    if (zenon == null || address == null) {
      return Center(
        child: Text(
          context.l10n.noWalletAddressSelected,
          style: TextStyle(color: context.syriusTheme.textMuted),
        ),
      );
    }

    return MultiBlocProvider(
      providers: <SingleChildWidget>[
        BlocProvider<StakesBloc>(
          create: (_) =>
              StakesBloc(zenon: zenon!)
                ..add(InfiniteListRequested(address: address)),
        ),
        BlocProvider<UncollectedStakingRewardsBloc>(
          create: (_) =>
              UncollectedStakingRewardsBloc(zenon: zenon!)
                ..add(FetchRequestData(address: address)),
        ),
        BlocProvider<CancelStakeBloc>(
          create: (_) => CancelStakeBloc(
            accountBlockUtils: AccountBlockUtils(),
            zenon: zenon!,
            zenonAddressUtils: ZenonAddressUtils(),
          ),
        ),
        BlocProvider<PillarsBloc>(
          create: (_) =>
              PillarsBloc(zenon: zenon!)..add(const InfiniteListRequested()),
        ),
        BlocProvider<UncollectedPillarRewardsBloc>(
          create: (_) =>
              UncollectedPillarRewardsBloc(zenon: zenon!)
                ..add(FetchRequestData(address: address)),
        ),
        BlocProvider<DelegationBloc>(
          create: (_) => DelegationBloc(
            accountBlockUtils: AccountBlockUtils(),
            zenon: zenon!,
          ),
        ),
        BlocProvider<UndelegateBloc>(
          create: (_) => UndelegateBloc(
            accountBlockUtils: AccountBlockUtils(),
            zenon: zenon!,
          ),
        ),
        BlocProvider<FusedPlasmaBloc>(
          create: (_) =>
              FusedPlasmaBloc(zenon: zenon!)
                ..add(InfiniteListRequested(address: address)),
        ),
        BlocProvider<FusePlasmaBloc>(
          create: (_) => FusePlasmaBloc(
            accountBlockUtils: AccountBlockUtils(),
            zenon: zenon!,
            zenonAddressUtils: ZenonAddressUtils(),
          ),
        ),
        BlocProvider<CancelPlasmaBloc>(
          create: (_) => CancelPlasmaBloc(
            accountBlockUtils: AccountBlockUtils(),
            zenon: zenon!,
            zenonAddressUtils: ZenonAddressUtils(),
          ),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            child: Center(
              child: SyriusSegmentedControl<MobileEarnSection>(
                key: const Key('mobile_earn_segment_control'),
                selected: _section,
                onChanged: (MobileEarnSection next) {
                  setState(() => _section = next);
                },
                options: <SyriusSegmentOption<MobileEarnSection>>[
                  SyriusSegmentOption<MobileEarnSection>(
                    value: MobileEarnSection.staking,
                    label: context.l10n.staking,
                  ),
                  SyriusSegmentOption<MobileEarnSection>(
                    value: MobileEarnSection.pillars,
                    label: context.l10n.pillars,
                  ),
                  SyriusSegmentOption<MobileEarnSection>(
                    value: MobileEarnSection.plasma,
                    label: context.l10n.plasma,
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: switch (_section) {
              MobileEarnSection.staking => _MobileStakingSection(
                address: address,
              ),
              MobileEarnSection.pillars => _MobilePillarsSection(
                address: address,
              ),
              MobileEarnSection.plasma => _MobilePlasmaSection(
                address: address,
              ),
            },
          ),
        ],
      ),
    );
  }
}

class _MobileStakingSection extends StatefulWidget {
  const _MobileStakingSection({required this.address});

  final Address address;

  @override
  State<_MobileStakingSection> createState() => _MobileStakingSectionState();
}

class _MobileStakingSectionState extends State<_MobileStakingSection> {
  static final NumberFormat _amountFormat = NumberFormat('#,##0.####');
  final TextEditingController _amountController = TextEditingController();
  bool _showCreateDrawer = false;
  int _selectedMonths = 6;

  @override
  void dispose() {
    _amountController.dispose();
    super.dispose();
  }

  String _formatRaw(BigInt raw, int decimals, {required bool hidden}) {
    if (hidden) {
      return '••••';
    }
    final double val = double.tryParse(raw.addDecimals(decimals)) ?? 0;
    return _amountFormat.format(val);
  }

  void _submitStake(BuildContext context) {
    final String amountText = _amountController.text.trim();
    if (amountText.isEmpty || zenon == null) {
      return;
    }
    final int durationSeconds = stakeDurationForMonths(_selectedMonths);
    context.read<SendTransactionBloc>().add(
      SendTransactionInitiateFromBlock(
        block: zenon!.embedded.stake.stake(
          durationSeconds,
          amountText.extractDecimals(kZnnCoin.decimals),
        ),
        fromAddress: widget.address.toString(),
        reasonForGeneratingPlasma: context.l10n.createStake,
      ),
    );
  }

  void _collectRewards(BuildContext context) {
    if (zenon == null) {
      return;
    }
    context.read<SendTransactionBloc>().add(
      SendTransactionInitiateFromBlock(
        block: zenon!.embedded.stake.collectReward(),
        fromAddress: widget.address.toString(),
        reasonForGeneratingPlasma: context.l10n.collectStakingRewards,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final AppUiPreferencesNotifier uiPrefs = context
        .watch<AppUiPreferencesNotifier>();

    return BlocListener<SendTransactionBloc, SendTransactionState>(
      listenWhen: (SendTransactionState prev, SendTransactionState curr) =>
          prev.status != curr.status,
      listener: (BuildContext context, SendTransactionState state) {
        if (state.status == SendTransactionStatus.success) {
          setState(() {
            _amountController.clear();
            _showCreateDrawer = false;
          });
          context.read<StakesBloc>().add(
            InfiniteListRefreshRequested(address: widget.address),
          );
          context.read<UncollectedStakingRewardsBloc>().add(
            FetchRequestData(address: widget.address),
          );
        }
      },
      child: BlocBuilder<StakesBloc, InfiniteListState<StakeEntry>>(
        builder: (BuildContext context, InfiniteListState<StakeEntry> state) {
          final List<StakeEntry> stakes = state.data ?? const <StakeEntry>[];
          BigInt loadedTotal = BigInt.zero;
          for (final StakeEntry entry in stakes) {
            loadedTotal += entry.amount;
          }
          final BigInt totalStaked =
              context.read<StakesBloc>().totalStakedAmount ?? loadedTotal;
          final FetchState<UncollectedReward> uncollectedState = context
              .watch<UncollectedStakingRewardsBloc>()
              .state;
          final BigInt uncollectedQsr =
              uncollectedState is FetchPopulated<UncollectedReward>
              ? uncollectedState.data.qsrAmount
              : BigInt.zero;

          return ListView(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
            children: <Widget>[
              SyriusCard(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Wrap(
                      spacing: 24,
                      runSpacing: 12,
                      children: <Widget>[
                        SyriusMetricBlock(
                          label: context.l10n.staked,
                          value: _formatRaw(
                            totalStaked,
                            kZnnCoin.decimals,
                            hidden: uiPrefs.hideBalances,
                          ),
                          valueSuffix: kZnnCoin.symbol,
                          suffixColor: tokens.znnGreen,
                        ),
                        SyriusMetricBlock(
                          label: context.l10n.toCollect,
                          value: _formatRaw(
                            uncollectedQsr,
                            kQsrCoin.decimals,
                            hidden: uiPrefs.hideBalances,
                          ),
                          valueSuffix: kQsrCoin.symbol,
                          suffixColor: tokens.qsrBlue,
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: <Widget>[
                        if (uncollectedQsr > BigInt.zero) ...<Widget>[
                          Expanded(
                            child: SyriusPillButton(
                              label: context.l10n.collect,
                              height: 38,
                              onPressed: () => _collectRewards(context),
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                        Expanded(
                          child: _showCreateDrawer
                              ? SyriusPillButton(
                                  label: context.l10n.close,
                                  icon: Icons.close_rounded,
                                  height: 38,
                                  onPressed: () =>
                                      setState(() => _showCreateDrawer = false),
                                )
                              : SyriusGradientButton(
                                  key: const Key('mobile_open_stake_button'),
                                  label: context.l10n.stake,
                                  icon: Icons.add_rounded,
                                  height: 38,
                                  expanded: true,
                                  onPressed: () =>
                                      setState(() => _showCreateDrawer = true),
                                ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (_showCreateDrawer) ...<Widget>[
                const SizedBox(height: 10),
                _buildCreateStakeCard(context, tokens),
              ],
              const SizedBox(height: 12),
              SyriusCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                      child: Text(
                        context.l10n.stakes,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: tokens.textPrimary,
                        ),
                      ),
                    ),
                    const SyriusDivider(),
                    if (stakes.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(
                          context.l10n.noActiveStakingEntries,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: tokens.textMuted,
                          ),
                        ),
                      )
                    else
                      for (int i = 0; i < stakes.length; i++) ...<Widget>[
                        if (i > 0) const SyriusDivider(),
                        _buildStakeRow(context, tokens, uiPrefs, stakes[i]),
                      ],
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildCreateStakeCard(BuildContext context, SyriusThemeTokens tokens) {
    final MultipleBalanceState balState = context
        .watch<MultipleBalanceBloc>()
        .state;
    final BigInt availableZnn =
        balState.data?[widget.address.toString()]?.getBalance(
          kZnnCoin.tokenStandard,
        ) ??
        BigInt.zero;
    final List<int> monthChoices = buildValidStakeDurations()
        .map((Duration d) => d.inSeconds ~/ stakeTimeUnitSec)
        .toList(growable: false);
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
    final bool valid =
        amountText.isNotEmpty &&
        amountError == null &&
        canCreateStake(
          amountText: amountText,
          maxZnnBalance: availableZnn,
          months: _selectedMonths,
        );

    return SyriusCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            context.l10n.stakingDuration.toUpperCase(),
            style: tokens.microLabelStyle(),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: monthChoices
                .map(
                  (int m) => SyriusPillButton(
                    label: '${m}M',
                    compact: true,
                    highlighted: m == _selectedMonths,
                    onPressed: () => setState(() => _selectedMonths = m),
                  ),
                )
                .toList(growable: false),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _amountController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              filled: true,
              fillColor: tokens.surfaceElevated,
              hintText: context.l10n.znnAmount,
              errorText: amountError,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
              ),
              suffixIcon: TextButton(
                onPressed: availableZnn > BigInt.zero
                    ? () {
                        setState(() {
                          _amountController.text = availableZnn.addDecimals(
                            kZnnCoin.decimals,
                          );
                        });
                      }
                    : null,
                child: Text(context.l10n.max.toUpperCase()),
              ),
            ),
          ),
          const SizedBox(height: 12),
          SyriusGradientButton(
            label: context.l10n.createStakeTitle,
            height: 42,
            expanded: true,
            onPressed: valid ? () => _submitStake(context) : null,
          ),
        ],
      ),
    );
  }

  Widget _buildStakeRow(
    BuildContext context,
    SyriusThemeTokens tokens,
    AppUiPreferencesNotifier uiPrefs,
    StakeEntry entry,
  ) {
    final DateTime expiresAt = DateTime.fromMillisecondsSinceEpoch(
      entry.expirationTimestamp * 1000,
    );
    final bool isExpired = DateTime.now().isAfter(expiresAt);
    final String formatted = _formatRaw(
      entry.amount,
      kZnnCoin.decimals,
      hidden: uiPrefs.hideBalances,
    );
    final String amountText = '$formatted ${kZnnCoin.symbol}';

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  amountText,
                  style: tokens.monoStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: tokens.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                SyriusStatusBadge(
                  label: isExpired
                      ? context.l10n.unlocked
                      : DateFormat('d MMM yyyy').format(expiresAt),
                  tone: isExpired
                      ? SyriusBadgeTone.success
                      : SyriusBadgeTone.info,
                ),
              ],
            ),
          ),
          if (isExpired)
            SyriusPillButton(
              label: context.l10n.cancel,
              compact: true,
              onPressed: () {
                context.read<CancelStakeBloc>().add(
                  CancelStakeRequested(stakeHash: entry.id),
                );
              },
            ),
        ],
      ),
    );
  }
}

class _MobilePillarsSection extends StatefulWidget {
  const _MobilePillarsSection({required this.address});

  final Address address;

  @override
  State<_MobilePillarsSection> createState() => _MobilePillarsSectionState();
}

class _MobilePillarsSectionState extends State<_MobilePillarsSection> {
  static final NumberFormat _amountFormat = NumberFormat('#,##0.###');
  final TextEditingController _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _collectPillarRewards(BuildContext context) {
    if (zenon == null) {
      return;
    }
    context.read<SendTransactionBloc>().add(
      SendTransactionInitiateFromBlock(
        block: zenon!.embedded.pillar.collectReward(),
        fromAddress: widget.address.toString(),
        reasonForGeneratingPlasma: context.l10n.collectPillarRewards,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final AppUiPreferencesNotifier uiPrefs = context
        .watch<AppUiPreferencesNotifier>();
    final FetchState<DelegationInfo> delState = context
        .watch<DelegationStatsBloc>()
        .state;
    final DelegationInfo? delInfo = delState is FetchPopulated<DelegationInfo>
        ? delState.data
        : null;
    final FetchState<UncollectedReward> rewardState = context
        .watch<UncollectedPillarRewardsBloc>()
        .state;
    final BigInt uncollectedZnn =
        rewardState is FetchPopulated<UncollectedReward>
        ? rewardState.data.znnAmount
        : BigInt.zero;

    return MultiBlocListener(
      listeners: <SingleChildWidget>[
        BlocListener<DelegationBloc, DelegationState>(
          listener: (BuildContext context, DelegationState state) {
            if (state is DelegationDone) {
              context.read<DelegationStatsBloc>().add(
                FetchRequestData(address: widget.address),
              );
            }
          },
        ),
        BlocListener<UndelegateBloc, UndelegateState>(
          listener: (BuildContext context, UndelegateState state) {
            if (state is UndelegateDone) {
              context.read<DelegationStatsBloc>().add(
                FetchRequestData(address: widget.address),
              );
            }
          },
        ),
      ],
      child: BlocBuilder<PillarsBloc, InfiniteListState<PillarInfo>>(
        builder: (BuildContext context, InfiniteListState<PillarInfo> state) {
          final String query = _searchController.text.trim().toLowerCase();
          final List<PillarInfo> allPillars =
              state.data ?? const <PillarInfo>[];
          final List<PillarInfo> filtered = query.isEmpty
              ? allPillars
              : allPillars
                    .where(
                      (PillarInfo p) => p.name.toLowerCase().contains(query),
                    )
                    .toList(growable: false);

          return ListView(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
            children: <Widget>[
              SyriusCard(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Wrap(
                      spacing: 24,
                      runSpacing: 12,
                      children: <Widget>[
                        SyriusMetricBlock(
                          label: context.l10n.delegatedTo,
                          value: delInfo?.name ?? context.l10n.notDelegated,
                        ),
                        SyriusMetricBlock(
                          label: context.l10n.toCollect,
                          value: uiPrefs.hideBalances
                              ? '••••'
                              : _amountFormat.format(
                                  double.tryParse(
                                        uncollectedZnn.addDecimals(
                                          kZnnCoin.decimals,
                                        ),
                                      ) ??
                                      0,
                                ),
                          valueSuffix: kZnnCoin.symbol,
                          suffixColor: tokens.znnGreen,
                        ),
                      ],
                    ),
                    if (uncollectedZnn > BigInt.zero ||
                        delInfo != null) ...<Widget>[
                      const SizedBox(height: 14),
                      Row(
                        children: <Widget>[
                          if (uncollectedZnn > BigInt.zero)
                            Expanded(
                              child: SyriusGradientButton(
                                label: context.l10n.collect,
                                height: 38,
                                expanded: true,
                                onPressed: () => _collectPillarRewards(context),
                              ),
                            ),
                          if (uncollectedZnn > BigInt.zero && delInfo != null)
                            const SizedBox(width: 8),
                          if (delInfo != null)
                            Expanded(
                              child: SyriusPillButton(
                                label: context.l10n.undelegate,
                                destructive: true,
                                height: 38,
                                onPressed: () {
                                  context.read<UndelegateBloc>().add(
                                    UndelegateRequested(
                                      address: widget.address,
                                    ),
                                  );
                                },
                              ),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _searchController,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  filled: true,
                  fillColor: tokens.surface,
                  prefixIcon: Icon(
                    Icons.search_rounded,
                    size: 18,
                    color: tokens.textMuted,
                  ),
                  hintText: context.l10n.searchPlaceholder,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: tokens.border),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: tokens.borderStrong),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              SyriusCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    for (int i = 0; i < filtered.length; i++) ...<Widget>[
                      if (i > 0) const SyriusDivider(),
                      _buildPillarRow(
                        context,
                        tokens,
                        filtered[i],
                        isDelegated: delInfo?.name == filtered[i].name,
                      ),
                    ],
                    if (filtered.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(
                          context.l10n.noResults,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: tokens.textMuted,
                          ),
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

  Widget _buildPillarRow(
    BuildContext context,
    SyriusThemeTokens tokens,
    PillarInfo pillar, {
    required bool isDelegated,
  }) {
    final double weightNum =
        double.tryParse(pillar.weight.addDecimals(kZnnCoin.decimals)) ?? 0;
    final String weightText =
        '${_amountFormat.format(weightNum)} ${kZnnCoin.symbol}';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Flexible(
                      child: Text(
                        pillar.name,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: tokens.textPrimary,
                        ),
                      ),
                    ),
                    if (isDelegated) ...<Widget>[
                      const SizedBox(width: 6),
                      SyriusStatusBadge(
                        label: context.l10n.delegated,
                        tone: SyriusBadgeTone.success,
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '$weightText · ${pillar.giveDelegateRewardPercentage}%',
                  style: tokens.monoStyle(
                    fontSize: 11.5,
                    color: tokens.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          SyriusPillButton(
            label: isDelegated
                ? context.l10n.delegated
                : context.l10n.delegateKey,
            compact: true,
            onPressed: isDelegated
                ? null
                : () {
                    context.read<DelegationBloc>().add(
                      DelegationRequested(
                        address: widget.address,
                        pillarName: pillar.name,
                      ),
                    );
                  },
          ),
        ],
      ),
    );
  }
}

class _MobilePlasmaSection extends StatefulWidget {
  const _MobilePlasmaSection({required this.address});

  final Address address;

  @override
  State<_MobilePlasmaSection> createState() => _MobilePlasmaSectionState();
}

class _MobilePlasmaSectionState extends State<_MobilePlasmaSection> {
  static final NumberFormat _intFormat = NumberFormat.decimalPattern();
  static final NumberFormat _amountFormat = NumberFormat('#,##0.####');
  final TextEditingController _amountController = TextEditingController();
  bool _showFuseDrawer = false;

  @override
  void dispose() {
    _amountController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final AppUiPreferencesNotifier uiPrefs = context
        .watch<AppUiPreferencesNotifier>();

    return MultiBlocListener(
      listeners: <SingleChildWidget>[
        BlocListener<FusePlasmaBloc, FusePlasmaState>(
          listener: (BuildContext context, FusePlasmaState state) {
            if (state is FusePlasmaDone) {
              setState(() {
                _amountController.clear();
                _showFuseDrawer = false;
              });
              context.read<FusedPlasmaBloc>().add(
                InfiniteListRefreshRequested(address: widget.address),
              );
            }
          },
        ),
        BlocListener<CancelPlasmaBloc, CancelPlasmaState>(
          listener: (BuildContext context, CancelPlasmaState state) {
            if (state is CancelPlasmaDone) {
              context.read<FusedPlasmaBloc>().add(
                InfiniteListRefreshRequested(address: widget.address),
              );
            }
          },
        ),
      ],
      child:
          BlocBuilder<FusedPlasmaBloc, InfiniteListState<FusionEntryWrapper>>(
            builder:
                (
                  BuildContext context,
                  InfiniteListState<FusionEntryWrapper> fusedState,
                ) {
                  final List<FusionEntryWrapper> entries =
                      fusedState.data ?? const <FusionEntryWrapper>[];
                  final PlasmaInfoWrapper? currentPlasmaInfo =
                      _findCurrentPlasma(context);
                  final int plasmaVal =
                      currentPlasmaInfo?.plasmaInfo.currentPlasma ?? 0;
                  final int maxPlasma = math.max(
                    currentPlasmaInfo?.plasmaInfo.maxPlasma ?? 100000,
                    1,
                  );
                  final double progress = (plasmaVal / maxPlasma).clamp(
                    0.0,
                    1.0,
                  );
                  final BigInt fusedQsr =
                      currentPlasmaInfo?.plasmaInfo.qsrAmount ?? BigInt.zero;
                  final int sendsEst = plasmaVal ~/ 21000;

                  return ListView(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                    children: <Widget>[
                      SyriusCard(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            Row(
                              children: <Widget>[
                                Container(
                                  width: 56,
                                  height: 56,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    gradient: RadialGradient(
                                      colors: <Color>[
                                        const Color(
                                          0xFF7B61FF,
                                        ).withValues(alpha: 0.45),
                                        tokens.qsrBlue.withValues(alpha: 0.12),
                                        Colors.transparent,
                                      ],
                                    ),
                                  ),
                                  child: Icon(
                                    Icons.bolt_rounded,
                                    size: 30,
                                    color: tokens.qsrBlue,
                                  ),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: <Widget>[
                                      Text(
                                        context.l10n.plasma.toUpperCase(),
                                        style: tokens.microLabelStyle(),
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        _intFormat.format(plasmaVal),
                                        style: tokens.monoStyle(
                                          fontSize: 22,
                                          fontWeight: FontWeight.w700,
                                          color: tokens.textPrimary,
                                        ),
                                      ),
                                      Text(
                                        context.l10n.enoughForAboutSends(
                                          sendsEst,
                                        ),
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          color: tokens.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            SyriusPlasmaBar(progress: progress),
                            const SizedBox(height: 14),
                            Row(
                              children: <Widget>[
                                Expanded(
                                  child: SyriusMetricBlock(
                                    label: context.l10n.fused,
                                    value: uiPrefs.hideBalances
                                        ? '••••'
                                        : _amountFormat.format(
                                            double.tryParse(
                                                  fusedQsr.addDecimals(
                                                    kQsrCoin.decimals,
                                                  ),
                                                ) ??
                                                0,
                                          ),
                                    valueSuffix: kQsrCoin.symbol,
                                    suffixColor: tokens.qsrBlue,
                                  ),
                                ),
                                if (_showFuseDrawer)
                                  SyriusPillButton(
                                    label: context.l10n.close,
                                    icon: Icons.close_rounded,
                                    height: 38,
                                    onPressed: () =>
                                        setState(() => _showFuseDrawer = false),
                                  )
                                else
                                  SyriusGradientButton(
                                    key: const Key('mobile_open_fuse_button'),
                                    label: context.l10n.fuse,
                                    icon: Icons.bolt_rounded,
                                    height: 38,
                                    onPressed: () =>
                                        setState(() => _showFuseDrawer = true),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      if (_showFuseDrawer) ...<Widget>[
                        const SizedBox(height: 10),
                        _buildFuseCard(context, tokens),
                      ],
                      const SizedBox(height: 12),
                      SyriusCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            Padding(
                              padding: const EdgeInsets.fromLTRB(
                                16,
                                12,
                                16,
                                12,
                              ),
                              child: Text(
                                context.l10n.fusedPlasmaTitle,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: tokens.textPrimary,
                                ),
                              ),
                            ),
                            const SyriusDivider(),
                            if (entries.isEmpty)
                              Padding(
                                padding: const EdgeInsets.all(16),
                                child: Text(
                                  context.l10n.noFusedPlasmaEntries,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: tokens.textMuted,
                                  ),
                                ),
                              )
                            else
                              for (
                                int i = 0;
                                i < entries.length;
                                i++
                              ) ...<Widget>[
                                if (i > 0) const SyriusDivider(),
                                _buildFusionRow(
                                  context,
                                  tokens,
                                  uiPrefs,
                                  entries[i],
                                ),
                              ],
                          ],
                        ),
                      ),
                    ],
                  );
                },
          ),
    );
  }

  PlasmaInfoWrapper? _findCurrentPlasma(BuildContext context) {
    try {
      final List<PlasmaInfoWrapper> list =
          context.watch<PlasmaStatsBloc>().state.data ??
          const <PlasmaInfoWrapper>[];
      for (final PlasmaInfoWrapper item in list) {
        if (item.address == widget.address.toString()) {
          return item;
        }
      }
      return list.isNotEmpty ? list.first : null;
    } on Object {
      return null;
    }
  }

  Widget _buildFuseCard(BuildContext context, SyriusThemeTokens tokens) {
    final MultipleBalanceState balState = context
        .watch<MultipleBalanceBloc>()
        .state;
    final BigInt availableQsr =
        balState.data?[widget.address.toString()]?.getBalance(
          kQsrCoin.tokenStandard,
        ) ??
        BigInt.zero;
    final String amountText = _amountController.text.trim();
    final String? amountError = amountText.isNotEmpty
        ? InputValidators.correctValue(
            amountText,
            availableQsr,
            kQsrCoin.decimals,
            fuseMinQsrAmount,
            canBeEqualToMin: true,
            l10n: context.l10n,
          )
        : null;
    final bool valid = amountText.isNotEmpty && amountError == null;

    return SyriusCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            context.l10n.fusePlasmaTitle,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: tokens.textPrimary,
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _amountController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              filled: true,
              fillColor: tokens.surfaceElevated,
              hintText: context.l10n.qsrAmount,
              errorText: amountError,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
          ),
          const SizedBox(height: 12),
          SyriusGradientButton(
            label: context.l10n.fuse,
            height: 42,
            expanded: true,
            onPressed: valid
                ? () {
                    context.read<FusePlasmaBloc>().add(
                      FusePlasmaRequested(
                        beneficiaryAddress: widget.address.toString(),
                        amount: amountText.extractDecimals(kQsrCoin.decimals),
                      ),
                    );
                  }
                : null,
          ),
        ],
      ),
    );
  }

  Widget _buildFusionRow(
    BuildContext context,
    SyriusThemeTokens tokens,
    AppUiPreferencesNotifier uiPrefs,
    FusionEntryWrapper wrapper,
  ) {
    final FusionEntry entry = wrapper.fusionEntry;
    final String formattedQsr = entry.qsrAmount.addDecimals(kQsrCoin.decimals);
    final String qsrText = uiPrefs.hideBalances
        ? '•••• ${kQsrCoin.symbol}'
        : '$formattedQsr ${kQsrCoin.symbol}';

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  qsrText,
                  style: tokens.monoStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: tokens.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                SyriusStatusBadge(
                  label: wrapper.isRevocable
                      ? context.l10n.cancelable
                      : '#${entry.expirationHeight}',
                  tone: wrapper.isRevocable
                      ? SyriusBadgeTone.success
                      : SyriusBadgeTone.info,
                ),
              ],
            ),
          ),
          if (wrapper.isRevocable)
            SyriusPillButton(
              label: context.l10n.cancel,
              compact: true,
              onPressed: () {
                context.read<CancelPlasmaBloc>().add(
                  CancelPlasmaRequested(plasmaHash: entry.id),
                );
              },
            ),
        ],
      ),
    );
  }
}
