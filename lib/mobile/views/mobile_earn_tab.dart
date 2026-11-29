import 'dart:async';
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
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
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
    this.stakesBloc,
    this.uncollectedStakingRewardsBloc,
    this.cancelStakeBloc,
    this.pillarsBloc,
    this.uncollectedPillarRewardsBloc,
    this.delegationBloc,
    this.undelegateBloc,
    this.fusedPlasmaBloc,
    this.fusePlasmaBloc,
    this.cancelPlasmaBloc,
    super.key,
  });

  /// Active network context.
  final WalletNetwork network;

  /// Initial segment to display.
  final MobileEarnSection initialSection;

  /// Optional test override for [StakesBloc].
  final StakesBloc? stakesBloc;

  /// Optional test override for [UncollectedStakingRewardsBloc].
  final UncollectedStakingRewardsBloc? uncollectedStakingRewardsBloc;

  /// Optional test override for [CancelStakeBloc].
  final CancelStakeBloc? cancelStakeBloc;

  /// Optional test override for [PillarsBloc].
  final PillarsBloc? pillarsBloc;

  /// Optional test override for [UncollectedPillarRewardsBloc].
  final UncollectedPillarRewardsBloc? uncollectedPillarRewardsBloc;

  /// Optional test override for [DelegationBloc].
  final DelegationBloc? delegationBloc;

  /// Optional test override for [UndelegateBloc].
  final UndelegateBloc? undelegateBloc;

  /// Optional test override for [FusedPlasmaBloc].
  final FusedPlasmaBloc? fusedPlasmaBloc;

  /// Optional test override for [FusePlasmaBloc].
  final FusePlasmaBloc? fusePlasmaBloc;

  /// Optional test override for [CancelPlasmaBloc].
  final CancelPlasmaBloc? cancelPlasmaBloc;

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

  SingleChildWidget _provideOrCreate<T extends StateStreamableSource<Object?>>(
    T? injected,
    T Function(BuildContext context) create,
  ) {
    if (injected != null) {
      return BlocProvider<T>.value(value: injected);
    }
    return BlocProvider<T>(create: create);
  }

  @override
  Widget build(BuildContext context) {
    final Address? address =
        kSelectedAddress != null && kSelectedAddress!.isNotEmpty
        ? Address.parse(kSelectedAddress!)
        : null;

    if (zenon == null || address == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            context.l10n.noWalletAddressSelected,
            textAlign: TextAlign.center,
            style: TextStyle(color: context.syriusTheme.textMuted),
          ),
        ),
      );
    }

    return MultiBlocProvider(
      providers: <SingleChildWidget>[
        _provideOrCreate<StakesBloc>(
          widget.stakesBloc,
          (_) =>
              StakesBloc(zenon: zenon!)
                ..add(InfiniteListRequested(address: address)),
        ),
        _provideOrCreate<UncollectedStakingRewardsBloc>(
          widget.uncollectedStakingRewardsBloc,
          (_) =>
              UncollectedStakingRewardsBloc(zenon: zenon!)
                ..add(FetchRequestData(address: address)),
        ),
        _provideOrCreate<CancelStakeBloc>(
          widget.cancelStakeBloc,
          (_) => CancelStakeBloc(
            accountBlockUtils: AccountBlockUtils(),
            zenon: zenon!,
            zenonAddressUtils: ZenonAddressUtils(),
          ),
        ),
        _provideOrCreate<PillarsBloc>(
          widget.pillarsBloc,
          (_) => PillarsBloc(zenon: zenon!)..add(const InfiniteListRequested()),
        ),
        _provideOrCreate<UncollectedPillarRewardsBloc>(
          widget.uncollectedPillarRewardsBloc,
          (_) =>
              UncollectedPillarRewardsBloc(zenon: zenon!)
                ..add(FetchRequestData(address: address)),
        ),
        _provideOrCreate<DelegationBloc>(
          widget.delegationBloc,
          (_) => DelegationBloc(
            accountBlockUtils: AccountBlockUtils(),
            zenon: zenon!,
          ),
        ),
        _provideOrCreate<UndelegateBloc>(
          widget.undelegateBloc,
          (_) => UndelegateBloc(
            accountBlockUtils: AccountBlockUtils(),
            zenon: zenon!,
          ),
        ),
        _provideOrCreate<FusedPlasmaBloc>(
          widget.fusedPlasmaBloc,
          (_) =>
              FusedPlasmaBloc(zenon: zenon!)
                ..add(InfiniteListRequested(address: address)),
        ),
        _provideOrCreate<FusePlasmaBloc>(
          widget.fusePlasmaBloc,
          (_) => FusePlasmaBloc(
            accountBlockUtils: AccountBlockUtils(),
            zenon: zenon!,
            zenonAddressUtils: ZenonAddressUtils(),
          ),
        ),
        _provideOrCreate<CancelPlasmaBloc>(
          widget.cancelPlasmaBloc,
          (_) => CancelPlasmaBloc(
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
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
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

void _showEarnErrorSnackBar(BuildContext context, String message) {
  final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) {
    return;
  }
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

Widget _buildEarnErrorBanner(SyriusThemeTokens tokens, String message) {
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    decoration: BoxDecoration(
      color: tokens.errorSurface,
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: tokens.errorBorder),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Icon(Icons.error_outline_rounded, size: 17, color: tokens.error),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            message,
            style: TextStyle(fontSize: 12, color: tokens.error),
          ),
        ),
      ],
    ),
  );
}

class _PowStatusBuilder extends StatelessWidget {
  const _PowStatusBuilder({required this.builder});

  final Widget Function(BuildContext context, {required bool isPowGenerating})
  builder;

  @override
  Widget build(BuildContext context) {
    if (!sl.isRegistered<PowGeneratingStatusBloc>()) {
      return builder(context, isPowGenerating: false);
    }
    final PowGeneratingStatusBloc powBloc = sl<PowGeneratingStatusBloc>();
    return BlocBuilder<PowGeneratingStatusBloc, PowGeneratingStatusState>(
      bloc: powBloc,
      builder: (BuildContext context, PowGeneratingStatusState state) {
        return builder(context, isPowGenerating: state.isGenerating);
      },
    );
  }
}

enum _StakingSendAction { stake, collect }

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
  _StakingSendAction? _activeSendAction;
  Hash? _cancellingStakeId;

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

  Future<void> _submitStake(BuildContext context) async {
    final String amountText = _amountController.text.trim();
    if (amountText.isEmpty || zenon == null) {
      return;
    }
    final int durationSeconds = stakeDurationForMonths(_selectedMonths);
    final DateTime unlockDate = DateTime.now().add(
      Duration(seconds: durationSeconds),
    );
    final String unlockDateText = DateFormat('d MMM yyyy').format(unlockDate);
    final bool? confirmed = await showDialogWithNoAndYesOptions(
      context: context,
      isBarrierDismissible: false,
      title: context.l10n.confirmStake,
      description: context.l10n.stakeLockedForDurationUntil(
        amountText,
        kZnnCoin.symbol,
        _selectedMonths,
        unlockDateText,
      ),
    );
    if (!context.mounted || !(confirmed ?? false)) {
      return;
    }
    setState(() => _activeSendAction = _StakingSendAction.stake);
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
    setState(() => _activeSendAction = _StakingSendAction.collect);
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

    return MultiBlocListener(
      listeners: <SingleChildWidget>[
        BlocListener<SendTransactionBloc, SendTransactionState>(
          listenWhen: (SendTransactionState prev, SendTransactionState curr) =>
              prev.status != curr.status,
          listener: (BuildContext context, SendTransactionState state) {
            if (state.status == SendTransactionStatus.success) {
              setState(() {
                _activeSendAction = null;
                _amountController.clear();
                _showCreateDrawer = false;
              });
              context.read<StakesBloc>().add(
                InfiniteListRefreshRequested(address: widget.address),
              );
              context.read<UncollectedStakingRewardsBloc>().add(
                FetchRequestData(address: widget.address),
              );
            } else if (state.status == SendTransactionStatus.failure) {
              setState(() => _activeSendAction = null);
              final String message =
                  state.error?.localizedMessage(context.l10n) ??
                  context.l10n.errorWhileGeneratingStake;
              _showEarnErrorSnackBar(context, message);
            }
          },
        ),
        BlocListener<CancelStakeBloc, CancelStakeState>(
          listener: (BuildContext context, CancelStakeState state) {
            if (state is CancelStakeDone) {
              setState(() => _cancellingStakeId = null);
              context.read<StakesBloc>().add(
                InfiniteListRefreshRequested(address: widget.address),
              );
              context.read<UncollectedStakingRewardsBloc>().add(
                FetchRequestData(address: widget.address),
              );
            } else if (state is CancelStakeFailure) {
              setState(() => _cancellingStakeId = null);
              _showEarnErrorSnackBar(
                context,
                state.exception.localizedMessage(context.l10n),
              );
            }
          },
        ),
      ],
      child: _PowStatusBuilder(
        builder: (BuildContext context, {required bool isPowGenerating}) {
          final SendTransactionState sendState = context
              .watch<SendTransactionBloc>()
              .state;
          final CancelStakeState cancelState = context
              .watch<CancelStakeBloc>()
              .state;
          final bool isSending =
              sendState.status == SendTransactionStatus.loading;
          final bool isCancellingStake = cancelState is CancelStakeLoading;
          final bool isActionBusy =
              isSending || isCancellingStake || isPowGenerating;

          return BlocBuilder<StakesBloc, InfiniteListState<StakeEntry>>(
            builder:
                (BuildContext context, InfiniteListState<StakeEntry> state) {
                  final List<StakeEntry> stakes =
                      state.data ?? const <StakeEntry>[];
                  BigInt loadedTotal = BigInt.zero;
                  for (final StakeEntry entry in stakes) {
                    loadedTotal += entry.amount;
                  }
                  final BigInt totalStaked =
                      context.read<StakesBloc>().totalStakedAmount ??
                      loadedTotal;
                  final FetchState<UncollectedReward> uncollectedState = context
                      .watch<UncollectedStakingRewardsBloc>()
                      .state;
                  final BigInt uncollectedQsr =
                      uncollectedState is FetchPopulated<UncollectedReward>
                      ? uncollectedState.data.qsrAmount
                      : BigInt.zero;
                  final String? fetchError = _resolveStakingFetchError(
                    context,
                    state,
                    uncollectedState,
                  );

                  return ListView(
                    padding: EdgeInsets.fromLTRB(
                      12,
                      4,
                      12,
                      24 + MediaQuery.viewInsetsOf(context).bottom,
                    ),
                    children: <Widget>[
                      if (fetchError != null) ...<Widget>[
                        _buildEarnErrorBanner(tokens, fetchError),
                        const SizedBox(height: 10),
                      ],
                      SyriusCard(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            Wrap(
                              spacing: 24,
                              runSpacing: 12,
                              children: <Widget>[
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: SyriusMetricBlock(
                                    label: context.l10n.staked,
                                    value: _formatRaw(
                                      totalStaked,
                                      kZnnCoin.decimals,
                                      hidden: uiPrefs.hideBalances,
                                    ),
                                    valueSuffix: kZnnCoin.symbol,
                                    suffixColor: tokens.znnGreen,
                                  ),
                                ),
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: SyriusMetricBlock(
                                    label: context.l10n.toCollect,
                                    value: _formatRaw(
                                      uncollectedQsr,
                                      kQsrCoin.decimals,
                                      hidden: uiPrefs.hideBalances,
                                    ),
                                    valueSuffix: kQsrCoin.symbol,
                                    suffixColor: tokens.qsrBlue,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 14),
                            Row(
                              children: <Widget>[
                                if (uncollectedQsr > BigInt.zero) ...<Widget>[
                                  Expanded(
                                    child: SyriusPillButton(
                                      key: const Key(
                                        'mobile_staking_collect_button',
                                      ),
                                      label: context.l10n.collect,
                                      height: 38,
                                      isLoading:
                                          isSending &&
                                          _activeSendAction ==
                                              _StakingSendAction.collect,
                                      onPressed: isActionBusy
                                          ? null
                                          : () => _collectRewards(context),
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
                                          onPressed: () => setState(
                                            () => _showCreateDrawer = false,
                                          ),
                                        )
                                      : SyriusGradientButton(
                                          key: const Key(
                                            'mobile_open_stake_button',
                                          ),
                                          label: context.l10n.stake,
                                          icon: Icons.add_rounded,
                                          height: 38,
                                          expanded: true,
                                          onPressed: () => setState(
                                            () => _showCreateDrawer = true,
                                          ),
                                        ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      if (_showCreateDrawer) ...<Widget>[
                        const SizedBox(height: 10),
                        _buildCreateStakeCard(
                          context,
                          tokens,
                          isActionBusy: isActionBusy,
                          isSubmittingStake:
                              isSending &&
                              _activeSendAction == _StakingSendAction.stake,
                        ),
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
                              for (
                                int i = 0;
                                i < stakes.length;
                                i++
                              ) ...<Widget>[
                                if (i > 0) const SyriusDivider(),
                                _buildStakeRow(
                                  context,
                                  tokens,
                                  uiPrefs,
                                  stakes[i],
                                  isActionBusy: isActionBusy,
                                  isCancellingThis:
                                      isCancellingStake &&
                                      _cancellingStakeId == stakes[i].id,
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

  String? _resolveStakingFetchError(
    BuildContext context,
    InfiniteListState<StakeEntry> stakesState,
    FetchState<UncollectedReward> uncollectedState,
  ) {
    if (stakesState.status == InfiniteListStatus.failure &&
        stakesState.error != null &&
        stakesState.error is! NoActiveStakingEntriesException) {
      return stakesState.error!.localizedMessage(context.l10n);
    }
    if (uncollectedState is FetchFailure<UncollectedReward>) {
      return uncollectedState.exception.localizedMessage(context.l10n);
    }
    return null;
  }

  Widget _buildCreateStakeCard(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required bool isActionBusy,
    required bool isSubmittingStake,
  }) {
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
                    onPressed: isActionBusy
                        ? null
                        : () => setState(() => _selectedMonths = m),
                  ),
                )
                .toList(growable: false),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('mobile_stake_amount_field'),
            controller: _amountController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              filled: true,
              fillColor: tokens.surfaceElevated,
              hintText: context.l10n.znnAmount,
              errorText: amountError,
              errorMaxLines: 2,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
              ),
              suffixIcon: TextButton(
                onPressed: availableZnn > BigInt.zero && !isActionBusy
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
            key: const Key('mobile_staking_create_submit_button'),
            label: context.l10n.createStakeTitle,
            height: 42,
            expanded: true,
            isLoading: isSubmittingStake,
            onPressed: valid && !isActionBusy
                ? () => unawaited(_submitStake(context))
                : null,
          ),
        ],
      ),
    );
  }

  Widget _buildStakeRow(
    BuildContext context,
    SyriusThemeTokens tokens,
    AppUiPreferencesNotifier uiPrefs,
    StakeEntry entry, {
    required bool isActionBusy,
    required bool isCancellingThis,
  }) {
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
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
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
          if (isExpired) ...<Widget>[
            const SizedBox(width: 8),
            SyriusPillButton(
              key: Key('mobile_cancel_stake_${entry.id}'),
              label: context.l10n.cancel,
              compact: true,
              isLoading: isCancellingThis,
              onPressed: isActionBusy
                  ? null
                  : () {
                      setState(() => _cancellingStakeId = entry.id);
                      context.read<CancelStakeBloc>().add(
                        CancelStakeRequested(stakeHash: entry.id),
                      );
                    },
            ),
          ],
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
  String? _delegatingPillarName;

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
              setState(() => _delegatingPillarName = null);
              context.read<DelegationStatsBloc>().add(
                FetchRequestData(address: widget.address),
              );
            } else if (state is DelegationFailure) {
              setState(() => _delegatingPillarName = null);
              _showEarnErrorSnackBar(
                context,
                state.exception.localizedMessage(context.l10n),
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
            } else if (state is UndelegateFailure) {
              _showEarnErrorSnackBar(
                context,
                state.exception.localizedMessage(context.l10n),
              );
            }
          },
        ),
        BlocListener<SendTransactionBloc, SendTransactionState>(
          listenWhen: (SendTransactionState prev, SendTransactionState curr) =>
              prev.status != curr.status,
          listener: (BuildContext context, SendTransactionState state) {
            if (state.status == SendTransactionStatus.success) {
              context.read<UncollectedPillarRewardsBloc>().add(
                FetchRequestData(address: widget.address),
              );
            } else if (state.status == SendTransactionStatus.failure) {
              final String message =
                  state.error?.localizedMessage(context.l10n) ??
                  context.l10n.somethingWentWrong;
              _showEarnErrorSnackBar(context, message);
            }
          },
        ),
      ],
      child: _PowStatusBuilder(
        builder: (BuildContext context, {required bool isPowGenerating}) {
          final bool isDelegating =
              context.watch<DelegationBloc>().state is DelegationLoading;
          final bool isUndelegating =
              context.watch<UndelegateBloc>().state is UndelegateLoading;
          final bool isSending =
              context.watch<SendTransactionBloc>().state.status ==
              SendTransactionStatus.loading;
          final bool isActionBusy =
              isDelegating || isUndelegating || isSending || isPowGenerating;

          return BlocBuilder<PillarsBloc, InfiniteListState<PillarInfo>>(
            builder:
                (BuildContext context, InfiniteListState<PillarInfo> state) {
                  final String query = _searchController.text
                      .trim()
                      .toLowerCase();
                  final List<PillarInfo> allPillars =
                      state.data ?? const <PillarInfo>[];
                  final List<PillarInfo> filtered = query.isEmpty
                      ? allPillars
                      : allPillars
                            .where(
                              (PillarInfo p) =>
                                  p.name.toLowerCase().contains(query),
                            )
                            .toList(growable: false);
                  final String? fetchError = _resolvePillarsFetchError(
                    context,
                    state,
                    delState,
                    rewardState,
                  );

                  return ListView(
                    padding: EdgeInsets.fromLTRB(
                      12,
                      4,
                      12,
                      24 + MediaQuery.viewInsetsOf(context).bottom,
                    ),
                    children: <Widget>[
                      if (fetchError != null) ...<Widget>[
                        _buildEarnErrorBanner(tokens, fetchError),
                        const SizedBox(height: 10),
                      ],
                      SyriusCard(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            Wrap(
                              spacing: 24,
                              runSpacing: 12,
                              children: <Widget>[
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: SyriusMetricBlock(
                                    label: context.l10n.delegatedTo,
                                    value:
                                        delInfo?.name ??
                                        context.l10n.notDelegated,
                                  ),
                                ),
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: SyriusMetricBlock(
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
                                        key: const Key(
                                          'mobile_pillars_collect_button',
                                        ),
                                        label: context.l10n.collect,
                                        height: 38,
                                        expanded: true,
                                        isLoading: isSending,
                                        onPressed: isActionBusy
                                            ? null
                                            : () => _collectPillarRewards(
                                                context,
                                              ),
                                      ),
                                    ),
                                  if (uncollectedZnn > BigInt.zero &&
                                      delInfo != null)
                                    const SizedBox(width: 8),
                                  if (delInfo != null)
                                    Expanded(
                                      child: SyriusPillButton(
                                        key: const Key(
                                          'mobile_pillars_undelegate_button',
                                        ),
                                        label: context.l10n.undelegate,
                                        destructive: true,
                                        height: 38,
                                        isLoading: isUndelegating,
                                        onPressed: isActionBusy
                                            ? null
                                            : () {
                                                context
                                                    .read<UndelegateBloc>()
                                                    .add(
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
                            for (
                              int i = 0;
                              i < filtered.length;
                              i++
                            ) ...<Widget>[
                              if (i > 0) const SyriusDivider(),
                              _buildPillarRow(
                                context,
                                tokens,
                                filtered[i],
                                isDelegated: delInfo?.name == filtered[i].name,
                                isActionBusy: isActionBusy,
                                isDelegatingThis:
                                    isDelegating &&
                                    _delegatingPillarName == filtered[i].name,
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
          );
        },
      ),
    );
  }

  String? _resolvePillarsFetchError(
    BuildContext context,
    InfiniteListState<PillarInfo> pillarsState,
    FetchState<DelegationInfo> delState,
    FetchState<UncollectedReward> rewardState,
  ) {
    if (pillarsState.status == InfiniteListStatus.failure &&
        pillarsState.error != null) {
      return pillarsState.error!.localizedMessage(context.l10n);
    }
    if (delState is FetchFailure<DelegationInfo> &&
        delState.exception is! NoDelegationStatsException) {
      return delState.exception.localizedMessage(context.l10n);
    }
    if (rewardState is FetchFailure<UncollectedReward>) {
      return rewardState.exception.localizedMessage(context.l10n);
    }
    return null;
  }

  Widget _buildPillarRow(
    BuildContext context,
    SyriusThemeTokens tokens,
    PillarInfo pillar, {
    required bool isDelegated,
    required bool isActionBusy,
    required bool isDelegatingThis,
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
                        maxLines: 1,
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
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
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
            key: Key('mobile_delegate_pillar_${pillar.name}'),
            label: isDelegated
                ? context.l10n.delegated
                : context.l10n.delegateKey,
            compact: true,
            isLoading: isDelegatingThis,
            onPressed: (isDelegated || isActionBusy)
                ? null
                : () {
                    setState(() => _delegatingPillarName = pillar.name);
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
  Hash? _cancellingPlasmaId;

  @override
  void dispose() {
    _amountController.dispose();
    super.dispose();
  }

  void _refreshPlasmaStats(BuildContext context) {
    try {
      context.read<PlasmaStatsBloc>().add(const InfiniteListRefreshRequested());
    } on Object {
      // Optional in isolated widget tests.
    }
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
              _refreshPlasmaStats(context);
            } else if (state is FusePlasmaFailure) {
              _showEarnErrorSnackBar(
                context,
                state.exception.localizedMessage(context.l10n),
              );
            }
          },
        ),
        BlocListener<CancelPlasmaBloc, CancelPlasmaState>(
          listener: (BuildContext context, CancelPlasmaState state) {
            if (state is CancelPlasmaDone) {
              setState(() => _cancellingPlasmaId = null);
              context.read<FusedPlasmaBloc>().add(
                InfiniteListRefreshRequested(address: widget.address),
              );
              _refreshPlasmaStats(context);
            } else if (state is CancelPlasmaFailure) {
              setState(() => _cancellingPlasmaId = null);
              _showEarnErrorSnackBar(
                context,
                state.exception.localizedMessage(context.l10n),
              );
            }
          },
        ),
      ],
      child: _PowStatusBuilder(
        builder: (BuildContext context, {required bool isPowGenerating}) {
          final bool isFusing =
              context.watch<FusePlasmaBloc>().state is FusePlasmaLoading;
          final bool isCancellingPlasma =
              context.watch<CancelPlasmaBloc>().state is CancelPlasmaLoading;
          final bool isActionBusy =
              isFusing || isCancellingPlasma || isPowGenerating;

          return BlocBuilder<
            FusedPlasmaBloc,
            InfiniteListState<FusionEntryWrapper>
          >(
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
                  final String? fetchError = _resolvePlasmaFetchError(
                    context,
                    fusedState,
                  );

                  return ListView(
                    padding: EdgeInsets.fromLTRB(
                      12,
                      4,
                      12,
                      24 + MediaQuery.viewInsetsOf(context).bottom,
                    ),
                    children: <Widget>[
                      if (fetchError != null) ...<Widget>[
                        _buildEarnErrorBanner(tokens, fetchError),
                        const SizedBox(height: 10),
                      ],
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
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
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
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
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
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerLeft,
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
                                ),
                                const SizedBox(width: 10),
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
                        _buildFuseCard(
                          context,
                          tokens,
                          isActionBusy: isActionBusy,
                          isFusing: isFusing,
                        ),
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
                                  isActionBusy: isActionBusy,
                                  isCancellingThis:
                                      isCancellingPlasma &&
                                      _cancellingPlasmaId ==
                                          entries[i].fusionEntry.id,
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

  String? _resolvePlasmaFetchError(
    BuildContext context,
    InfiniteListState<FusionEntryWrapper> fusedState,
  ) {
    if (fusedState.status == InfiniteListStatus.failure &&
        fusedState.error != null) {
      return fusedState.error!.localizedMessage(context.l10n);
    }
    try {
      final InfiniteListState<PlasmaInfoWrapper> statsState = context
          .watch<PlasmaStatsBloc>()
          .state;
      if (statsState.status == InfiniteListStatus.failure &&
          statsState.error != null) {
        return statsState.error!.localizedMessage(context.l10n);
      }
    } on Object {
      // Optional in isolated widget tests.
    }
    return null;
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
      return null;
    } on Object {
      return null;
    }
  }

  Widget _buildFuseCard(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required bool isActionBusy,
    required bool isFusing,
  }) {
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
            key: const Key('mobile_fuse_amount_field'),
            controller: _amountController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              filled: true,
              fillColor: tokens.surfaceElevated,
              hintText: context.l10n.qsrAmount,
              errorText: amountError,
              errorMaxLines: 2,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
          ),
          const SizedBox(height: 12),
          SyriusGradientButton(
            key: const Key('mobile_plasma_fuse_submit_button'),
            label: context.l10n.fuse,
            height: 42,
            expanded: true,
            isLoading: isFusing,
            onPressed: valid && !isActionBusy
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
    FusionEntryWrapper wrapper, {
    required bool isActionBusy,
    required bool isCancellingThis,
  }) {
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
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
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
          if (wrapper.isRevocable) ...<Widget>[
            const SizedBox(width: 8),
            SyriusPillButton(
              key: Key('mobile_cancel_plasma_${entry.id}'),
              label: context.l10n.cancel,
              compact: true,
              isLoading: isCancellingThis,
              onPressed: isActionBusy
                  ? null
                  : () {
                      setState(() => _cancellingPlasmaId = entry.id);
                      context.read<CancelPlasmaBloc>().add(
                        CancelPlasmaRequested(plasmaHash: entry.id),
                      );
                    },
            ),
          ],
        ],
      ),
    );
  }
}
