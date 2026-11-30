import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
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
    this.nowProvider,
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

  /// Optional clock override for stake expiration evaluation in tests.
  final DateTime Function()? nowProvider;

  @override
  State<MobileEarnTab> createState() => _MobileEarnTabState();
}

class _MobileEarnTabState extends State<MobileEarnTab> {
  late MobileEarnSection _section = widget.initialSection;
  String? _lastAddressString;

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

  void _refreshInjectedBlocsForAddress(Address address) {
    widget.stakesBloc?.add(InfiniteListRefreshRequested(address: address));
    widget.uncollectedStakingRewardsBloc?.add(
      FetchRequestData(address: address),
    );
    widget.uncollectedPillarRewardsBloc?.add(
      FetchRequestData(address: address),
    );
    widget.fusedPlasmaBloc?.add(InfiniteListRefreshRequested(address: address));
  }

  @override
  Widget build(BuildContext context) {
    try {
      context.watch<SelectedAddressNotifier>();
    } on ProviderNotFoundException {
      // Optional in isolated widget tests.
    }

    final Address? address =
        kSelectedAddress != null && kSelectedAddress!.isNotEmpty
        ? Address.parse(kSelectedAddress!)
        : null;

    if (zenon == null || address == null) {
      _lastAddressString = null;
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

    final String addressString = address.toString();
    if (_lastAddressString != null && _lastAddressString != addressString) {
      _refreshInjectedBlocsForAddress(address);
    }
    _lastAddressString = addressString;

    return MultiBlocProvider(
      key: ValueKey<String>('mobile_earn_providers_$addressString'),
      providers: <SingleChildWidget>[
        _provideOrCreate<StakesBloc>(
          widget.stakesBloc,
          (_) =>
              _AddressScopedStakesBloc(addressString, zenon: zenon!)
                ..add(InfiniteListRefreshRequested(address: address)),
        ),
        _provideOrCreate<UncollectedStakingRewardsBloc>(
          widget.uncollectedStakingRewardsBloc,
          (_) => _AddressScopedUncollectedStakingRewardsBloc(
            addressString,
            zenon: zenon!,
          )..add(FetchRequestData(address: address)),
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
          (_) =>
              PillarsBloc(zenon: zenon!)
                ..add(const InfiniteListRefreshRequested()),
        ),
        _provideOrCreate<UncollectedPillarRewardsBloc>(
          widget.uncollectedPillarRewardsBloc,
          (_) => _AddressScopedUncollectedPillarRewardsBloc(
            addressString,
            zenon: zenon!,
          )..add(FetchRequestData(address: address)),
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
              _AddressScopedFusedPlasmaBloc(addressString, zenon: zenon!)
                ..add(InfiniteListRefreshRequested(address: address)),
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
      child: _MobileEarnBody(
        key: ValueKey<String>('mobile_earn_body_$addressString'),
        address: address,
        section: _section,
        onSectionChanged: (MobileEarnSection next) {
          setState(() => _section = next);
        },
        nowProvider: widget.nowProvider ?? DateTime.now,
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

enum _EarnSendAction { stake, collectStakingRewards, collectPillarRewards }

class _MobileEarnBody extends StatefulWidget {
  const _MobileEarnBody({
    required this.address,
    required this.section,
    required this.onSectionChanged,
    required this.nowProvider,
    super.key,
  });

  final Address address;
  final MobileEarnSection section;
  final ValueChanged<MobileEarnSection> onSectionChanged;
  final DateTime Function() nowProvider;

  @override
  State<_MobileEarnBody> createState() => _MobileEarnBodyState();
}

class _MobileEarnBodyState extends State<_MobileEarnBody>
    with WidgetsBindingObserver {
  static final NumberFormat _stakeAmountFormat = NumberFormat('#,##0.####');
  static final NumberFormat _pillarAmountFormat = NumberFormat('#,##0.###');
  static final NumberFormat _intFormat = NumberFormat.decimalPattern();
  static const double _loadMoreScrollThresholdPx = 160;
  static const Duration _maxExpirationTimerStep = Duration(hours: 24);

  final TextEditingController _stakeAmountController = TextEditingController();
  final TextEditingController _pillarSearchController = TextEditingController();
  final TextEditingController _fuseAmountController = TextEditingController();

  bool _showCreateStakeDrawer = false;
  int _selectedStakeMonths = 6;
  bool _showFuseDrawer = false;

  _EarnSendAction? _activeSendAction;
  Hash? _cancellingStakeId;
  String? _delegatingPillarName;
  Hash? _cancellingPlasmaId;

  List<StakeEntry>? _lastRequestedStakesData;
  List<PillarInfo>? _lastRequestedPillarsData;
  List<FusionEntryWrapper>? _lastRequestedPlasmaData;

  Timer? _stakeExpirationTimer;
  DateTime? _scheduledStakeExpiration;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      _stakeExpirationTimer?.cancel();
      _stakeExpirationTimer = null;
      _scheduledStakeExpiration = null;
      setState(() {});
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stakeExpirationTimer?.cancel();
    _stakeAmountController.dispose();
    _pillarSearchController.dispose();
    _fuseAmountController.dispose();
    super.dispose();
  }

  String _formatStakeRaw(BigInt raw, int decimals, {required bool hidden}) {
    if (hidden) {
      return '••••';
    }
    final double val = double.tryParse(raw.addDecimals(decimals)) ?? 0;
    return _stakeAmountFormat.format(val);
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

  void _refreshDelegationStats(BuildContext context) {
    try {
      context.read<DelegationStatsBloc>().add(
        FetchRequestData(address: widget.address),
      );
    } on Object {
      // Optional in isolated widget tests.
    }
  }

  void _refreshPlasmaStats(BuildContext context) {
    try {
      context.read<PlasmaStatsBloc>().add(const InfiniteListRefreshRequested());
    } on Object {
      // Optional in isolated widget tests.
    }
  }

  void _scheduleNextStakeExpirationTimer(List<StakeEntry> stakes) {
    final DateTime now = widget.nowProvider();
    DateTime? earliestFuture;
    for (final StakeEntry entry in stakes) {
      final DateTime expiresAt = DateTime.fromMillisecondsSinceEpoch(
        entry.expirationTimestamp * 1000,
      );
      if (expiresAt.isAfter(now)) {
        if (earliestFuture == null || expiresAt.isBefore(earliestFuture)) {
          earliestFuture = expiresAt;
        }
      }
    }
    if (earliestFuture == _scheduledStakeExpiration) {
      return;
    }
    _stakeExpirationTimer?.cancel();
    _stakeExpirationTimer = null;
    _scheduledStakeExpiration = earliestFuture;
    if (earliestFuture == null) {
      return;
    }
    final Duration rawDelay = earliestFuture.difference(now);
    final Duration delay = rawDelay > _maxExpirationTimerStep
        ? _maxExpirationTimerStep
        : rawDelay + const Duration(milliseconds: 50);
    _stakeExpirationTimer = Timer(delay, () {
      _stakeExpirationTimer = null;
      _scheduledStakeExpiration = null;
      if (!mounted) {
        return;
      }
      setState(() {});
    });
  }

  void _requestMoreStakes(
    BuildContext context,
    InfiniteListState<StakeEntry> state, {
    bool force = false,
  }) {
    if (state.hasReachedMax) {
      return;
    }
    if (!force && state.status == InfiniteListStatus.failure) {
      return;
    }
    final StakesBloc bloc = context.read<StakesBloc>();
    if (_tryLoadingMoreListenable(bloc)?.value == true) {
      return;
    }
    if (!force && identical(_lastRequestedStakesData, state.data)) {
      return;
    }
    _lastRequestedStakesData = state.data;
    bloc.add(InfiniteListMoreRequested(address: widget.address));
  }

  void _requestMorePillars(
    BuildContext context,
    InfiniteListState<PillarInfo> state, {
    bool force = false,
  }) {
    if (state.hasReachedMax) {
      return;
    }
    if (!force && state.status == InfiniteListStatus.failure) {
      return;
    }
    final PillarsBloc bloc = context.read<PillarsBloc>();
    if (_tryLoadingMoreListenable(bloc)?.value == true) {
      return;
    }
    if (!force && identical(_lastRequestedPillarsData, state.data)) {
      return;
    }
    _lastRequestedPillarsData = state.data;
    bloc.add(const InfiniteListMoreRequested());
  }

  void _requestMorePlasma(
    BuildContext context,
    InfiniteListState<FusionEntryWrapper> state, {
    bool force = false,
  }) {
    if (state.hasReachedMax) {
      return;
    }
    if (!force && state.status == InfiniteListStatus.failure) {
      return;
    }
    final FusedPlasmaBloc bloc = context.read<FusedPlasmaBloc>();
    if (_tryLoadingMoreListenable(bloc)?.value == true) {
      return;
    }
    if (!force && identical(_lastRequestedPlasmaData, state.data)) {
      return;
    }
    _lastRequestedPlasmaData = state.data;
    bloc.add(InfiniteListMoreRequested(address: widget.address));
  }

  Widget _buildEarnPaginationFooter(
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

  Future<void> _submitStake(BuildContext context) async {
    final String amountText = _stakeAmountController.text.trim();
    if (amountText.isEmpty || zenon == null) {
      return;
    }
    final int durationSeconds = stakeDurationForMonths(_selectedStakeMonths);
    final DateTime unlockDate = widget.nowProvider().add(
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
        _selectedStakeMonths,
        unlockDateText,
      ),
    );
    if (!context.mounted || !(confirmed ?? false)) {
      return;
    }
    setState(() => _activeSendAction = _EarnSendAction.stake);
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

  void _collectStakingRewards(BuildContext context) {
    if (zenon == null) {
      return;
    }
    setState(() => _activeSendAction = _EarnSendAction.collectStakingRewards);
    context.read<SendTransactionBloc>().add(
      SendTransactionInitiateFromBlock(
        block: zenon!.embedded.stake.collectReward(),
        fromAddress: widget.address.toString(),
        reasonForGeneratingPlasma: context.l10n.collectStakingRewards,
      ),
    );
  }

  void _collectPillarRewards(BuildContext context) {
    if (zenon == null) {
      return;
    }
    setState(() => _activeSendAction = _EarnSendAction.collectPillarRewards);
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
    return MultiBlocListener(
      listeners: <SingleChildWidget>[
        BlocListener<SendTransactionBloc, SendTransactionState>(
          listenWhen: (SendTransactionState prev, SendTransactionState curr) =>
              prev.status != curr.status,
          listener: (BuildContext context, SendTransactionState state) {
            if (state.status == SendTransactionStatus.success) {
              final _EarnSendAction? completedAction = _activeSendAction;
              setState(() {
                _activeSendAction = null;
                if (completedAction == _EarnSendAction.stake) {
                  _stakeAmountController.clear();
                  _showCreateStakeDrawer = false;
                }
              });
              switch (completedAction) {
                case _EarnSendAction.stake:
                case _EarnSendAction.collectStakingRewards:
                  context.read<StakesBloc>().add(
                    InfiniteListRefreshRequested(address: widget.address),
                  );
                  context.read<UncollectedStakingRewardsBloc>().add(
                    FetchRequestData(address: widget.address),
                  );
                case _EarnSendAction.collectPillarRewards:
                  context.read<UncollectedPillarRewardsBloc>().add(
                    FetchRequestData(address: widget.address),
                  );
                case null:
                  context.read<StakesBloc>().add(
                    InfiniteListRefreshRequested(address: widget.address),
                  );
                  context.read<UncollectedStakingRewardsBloc>().add(
                    FetchRequestData(address: widget.address),
                  );
                  context.read<UncollectedPillarRewardsBloc>().add(
                    FetchRequestData(address: widget.address),
                  );
              }
            } else if (state.status == SendTransactionStatus.failure) {
              final _EarnSendAction? failedAction = _activeSendAction;
              setState(() => _activeSendAction = null);
              final String message =
                  state.error?.localizedMessage(context.l10n) ??
                  (failedAction == _EarnSendAction.stake
                      ? context.l10n.errorWhileGeneratingStake
                      : context.l10n.somethingWentWrong);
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
        BlocListener<DelegationBloc, DelegationState>(
          listener: (BuildContext context, DelegationState state) {
            if (state is DelegationDone) {
              setState(() => _delegatingPillarName = null);
              _refreshDelegationStats(context);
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
              _refreshDelegationStats(context);
            } else if (state is UndelegateFailure) {
              _showEarnErrorSnackBar(
                context,
                state.exception.localizedMessage(context.l10n),
              );
            }
          },
        ),
        BlocListener<FusePlasmaBloc, FusePlasmaState>(
          listener: (BuildContext context, FusePlasmaState state) {
            if (state is FusePlasmaDone) {
              setState(() {
                _fuseAmountController.clear();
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
                  selected: widget.section,
                  onChanged: widget.onSectionChanged,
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
            child: switch (widget.section) {
              MobileEarnSection.staking => _buildStakingSection(context),
              MobileEarnSection.pillars => _buildPillarsSection(context),
              MobileEarnSection.plasma => _buildPlasmaSection(context),
            },
          ),
        ],
      ),
    );
  }

  Widget _buildStakingSection(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final AppUiPreferencesNotifier uiPrefs = context
        .watch<AppUiPreferencesNotifier>();

    return _PowStatusBuilder(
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
          builder: (BuildContext context, InfiniteListState<StakeEntry> state) {
            final List<StakeEntry> rawStakes =
                state.data ?? const <StakeEntry>[];
            if (!identical(_lastRequestedStakesData, state.data)) {
              _lastRequestedStakesData = null;
            }
            final List<StakeEntry> stakes = rawStakes
                .where((StakeEntry entry) => entry.address == widget.address)
                .toList(growable: false);
            _scheduleNextStakeExpirationTimer(stakes);
            final bool hadForeignEntries = stakes.length != rawStakes.length;
            BigInt loadedTotal = BigInt.zero;
            for (final StakeEntry entry in stakes) {
              loadedTotal += entry.amount;
            }
            final BigInt totalStaked = hadForeignEntries
                ? loadedTotal
                : (context.read<StakesBloc>().totalStakedAmount ?? loadedTotal);
            final UncollectedStakingRewardsBloc uncollectedBloc = context
                .watch<UncollectedStakingRewardsBloc>();
            final FetchState<UncollectedReward> uncollectedState =
                uncollectedBloc.state;
            final BigInt uncollectedQsr =
                uncollectedState is FetchPopulated<UncollectedReward> &&
                    _isFetchStateMatchingAddress(
                      uncollectedBloc,
                      widget.address,
                    )
                ? uncollectedState.data.qsrAmount
                : BigInt.zero;
            final String? fetchError = _resolveStakingFetchError(
              context,
              state,
              uncollectedState,
            );
            final bool hasMore = !state.hasReachedMax && stakes.isNotEmpty;
            final ValueListenable<bool>? loadingMore =
                _tryLoadingMoreListenable(context.read<StakesBloc>());

            return NotificationListener<ScrollNotification>(
              onNotification: (ScrollNotification notification) {
                if (notification.metrics.pixels >=
                    notification.metrics.maxScrollExtent -
                        _loadMoreScrollThresholdPx) {
                  _requestMoreStakes(context, state);
                }
                return false;
              },
              child: ListView(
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
                                value: _formatStakeRaw(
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
                                value: _formatStakeRaw(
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
                                          _EarnSendAction.collectStakingRewards,
                                  onPressed: isActionBusy
                                      ? null
                                      : () => _collectStakingRewards(context),
                                ),
                              ),
                              const SizedBox(width: 8),
                            ],
                            Expanded(
                              child: _showCreateStakeDrawer
                                  ? SyriusPillButton(
                                      label: context.l10n.close,
                                      icon: Icons.close_rounded,
                                      height: 38,
                                      onPressed: () => setState(
                                        () => _showCreateStakeDrawer = false,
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
                                        () => _showCreateStakeDrawer = true,
                                      ),
                                    ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (_showCreateStakeDrawer) ...<Widget>[
                    const SizedBox(height: 10),
                    _buildCreateStakeCard(
                      context,
                      tokens,
                      isActionBusy: isActionBusy,
                      isSubmittingStake:
                          isSending &&
                          _activeSendAction == _EarnSendAction.stake,
                    ),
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
                        else ...<Widget>[
                          for (int i = 0; i < stakes.length; i++) ...<Widget>[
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
                          if (hasMore) ...<Widget>[
                            const SyriusDivider(),
                            _buildEarnPaginationFooter(
                              context,
                              tokens,
                              buttonKey: const Key(
                                'mobile_staking_load_more_button',
                              ),
                              hasError:
                                  state.status == InfiniteListStatus.failure,
                              loadingMore: loadingMore,
                              onLoadMore: () => _requestMoreStakes(
                                context,
                                state,
                                force: true,
                              ),
                            ),
                          ],
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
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
    final String amountText = _stakeAmountController.text.trim();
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
          months: _selectedStakeMonths,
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
                    highlighted: m == _selectedStakeMonths,
                    onPressed: isActionBusy
                        ? null
                        : () => setState(() => _selectedStakeMonths = m),
                  ),
                )
                .toList(growable: false),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('mobile_stake_amount_field'),
            controller: _stakeAmountController,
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
                          _stakeAmountController.text = availableZnn
                              .addDecimals(kZnnCoin.decimals);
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
    final bool isExpired = !widget.nowProvider().isBefore(expiresAt);
    final String formatted = _formatStakeRaw(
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

  Widget _buildPillarsSection(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final AppUiPreferencesNotifier uiPrefs = context
        .watch<AppUiPreferencesNotifier>();
    final DelegationStatsBloc delBloc = context.watch<DelegationStatsBloc>();
    final FetchState<DelegationInfo> delState = delBloc.state;
    final DelegationInfo? delInfo =
        delState is FetchPopulated<DelegationInfo> &&
            _isFetchStateMatchingAddress(delBloc, widget.address)
        ? delState.data
        : null;
    final UncollectedPillarRewardsBloc rewardBloc = context
        .watch<UncollectedPillarRewardsBloc>();
    final FetchState<UncollectedReward> rewardState = rewardBloc.state;
    final BigInt uncollectedZnn =
        rewardState is FetchPopulated<UncollectedReward> &&
            _isFetchStateMatchingAddress(rewardBloc, widget.address)
        ? rewardState.data.znnAmount
        : BigInt.zero;

    return _PowStatusBuilder(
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
          builder: (BuildContext context, InfiniteListState<PillarInfo> state) {
            final String query = _pillarSearchController.text
                .trim()
                .toLowerCase();
            final List<PillarInfo> allPillars =
                state.data ?? const <PillarInfo>[];
            if (!identical(_lastRequestedPillarsData, state.data)) {
              _lastRequestedPillarsData = null;
            }
            final List<PillarInfo> filtered = query.isEmpty
                ? allPillars
                : allPillars
                      .where(
                        (PillarInfo p) => p.name.toLowerCase().contains(query),
                      )
                      .toList(growable: false);
            final String? fetchError = _resolvePillarsFetchError(
              context,
              state,
              delState,
              rewardState,
            );
            final bool hasMore = !state.hasReachedMax && allPillars.isNotEmpty;
            final ValueListenable<bool>? loadingMore =
                _tryLoadingMoreListenable(context.read<PillarsBloc>());

            return NotificationListener<ScrollNotification>(
              onNotification: (ScrollNotification notification) {
                if (notification.metrics.pixels >=
                    notification.metrics.maxScrollExtent -
                        _loadMoreScrollThresholdPx) {
                  _requestMorePillars(context, state);
                }
                return false;
              },
              child: ListView(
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
                                    delInfo?.name ?? context.l10n.notDelegated,
                              ),
                            ),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: SyriusMetricBlock(
                                label: context.l10n.toCollect,
                                value: uiPrefs.hideBalances
                                    ? '••••'
                                    : _pillarAmountFormat.format(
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
                                    isLoading:
                                        isSending &&
                                        _activeSendAction ==
                                            _EarnSendAction
                                                .collectPillarRewards,
                                    onPressed: isActionBusy
                                        ? null
                                        : () => _collectPillarRewards(context),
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
                    controller: _pillarSearchController,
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
                        if (hasMore) ...<Widget>[
                          const SyriusDivider(),
                          _buildEarnPaginationFooter(
                            context,
                            tokens,
                            buttonKey: const Key(
                              'mobile_pillars_load_more_button',
                            ),
                            hasError:
                                state.status == InfiniteListStatus.failure,
                            loadingMore: loadingMore,
                            onLoadMore: () => _requestMorePillars(
                              context,
                              state,
                              force: true,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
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
        '${_pillarAmountFormat.format(weightNum)} ${kZnnCoin.symbol}';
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

  Widget _buildPlasmaSection(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final AppUiPreferencesNotifier uiPrefs = context
        .watch<AppUiPreferencesNotifier>();

    return _PowStatusBuilder(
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
                if (!identical(_lastRequestedPlasmaData, fusedState.data)) {
                  _lastRequestedPlasmaData = null;
                }
                final PlasmaInfoWrapper? currentPlasmaInfo = _findCurrentPlasma(
                  context,
                );
                final int plasmaVal =
                    currentPlasmaInfo?.plasmaInfo.currentPlasma ?? 0;
                final int maxPlasma = math.max(
                  currentPlasmaInfo?.plasmaInfo.maxPlasma ?? 100000,
                  1,
                );
                final double progress = (plasmaVal / maxPlasma).clamp(0.0, 1.0);
                final BigInt fusedQsr =
                    currentPlasmaInfo?.plasmaInfo.qsrAmount ?? BigInt.zero;
                final int sendsEst = plasmaVal ~/ 21000;
                final String? fetchError = _resolvePlasmaFetchError(
                  context,
                  fusedState,
                );
                final bool hasMore =
                    !fusedState.hasReachedMax && entries.isNotEmpty;
                final ValueListenable<bool>? loadingMore =
                    _tryLoadingMoreListenable(context.read<FusedPlasmaBloc>());

                return NotificationListener<ScrollNotification>(
                  onNotification: (ScrollNotification notification) {
                    if (notification.metrics.pixels >=
                        notification.metrics.maxScrollExtent -
                            _loadMoreScrollThresholdPx) {
                      _requestMorePlasma(context, fusedState);
                    }
                    return false;
                  },
                  child: ListView(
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
                                          : _stakeAmountFormat.format(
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
                            else ...<Widget>[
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
                              if (hasMore) ...<Widget>[
                                const SyriusDivider(),
                                _buildEarnPaginationFooter(
                                  context,
                                  tokens,
                                  buttonKey: const Key(
                                    'mobile_plasma_load_more_button',
                                  ),
                                  hasError:
                                      fusedState.status ==
                                      InfiniteListStatus.failure,
                                  loadingMore: loadingMore,
                                  onLoadMore: () => _requestMorePlasma(
                                    context,
                                    fusedState,
                                    force: true,
                                  ),
                                ),
                              ],
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
        );
      },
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
    final String amountText = _fuseAmountController.text.trim();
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
            controller: _fuseAmountController,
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

bool _isFetchStateMatchingAddress<T extends Object>(
  FetchBloc<T> bloc,
  Address address,
) {
  try {
    final Address? loadedAddress = bloc.loadedAddress;
    return loadedAddress == null || loadedAddress == address;
  } on Object {
    return true;
  }
}

class _AddressScopedStakesBloc extends StakesBloc {
  _AddressScopedStakesBloc(this._storageId, {required super.zenon});

  final String _storageId;

  @override
  String get storagePrefix => 'MobileStakesBloc';

  @override
  String get id => '_$_storageId';
}

class _AddressScopedUncollectedStakingRewardsBloc
    extends UncollectedStakingRewardsBloc {
  _AddressScopedUncollectedStakingRewardsBloc(
    this._storageId, {
    required super.zenon,
  });

  final String _storageId;

  @override
  String get storagePrefix => 'MobileUncollectedStakingRewardsBloc';

  @override
  String get id => '_$_storageId';
}

class _AddressScopedUncollectedPillarRewardsBloc
    extends UncollectedPillarRewardsBloc {
  _AddressScopedUncollectedPillarRewardsBloc(
    this._storageId, {
    required super.zenon,
  });

  final String _storageId;

  @override
  String get storagePrefix => 'MobileUncollectedPillarRewardsBloc';

  @override
  String get id => '_$_storageId';
}

class _AddressScopedFusedPlasmaBloc extends FusedPlasmaBloc {
  _AddressScopedFusedPlasmaBloc(this._storageId, {required super.zenon});

  final String _storageId;

  @override
  String get storagePrefix => 'MobileFusedPlasmaBloc';

  @override
  String get id => '_$_storageId';
}
