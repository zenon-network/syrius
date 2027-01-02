import 'dart:async';
import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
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

enum _MobilePillarSortField { weight, apr, uptime, name }

final class _PreparedMobilePillar {
  const _PreparedMobilePillar({
    required this.pillar,
    required this.rank,
    required this.weightLabel,
    required this.uptimePercent,
    required this.uptimeRatio,
    required this.apr,
    required this.aprLabel,
    required this.sharesLabel,
    required this.lowerName,
    required this.lowerProducer,
  });

  final PillarInfo pillar;
  final int rank;
  final String weightLabel;
  final int uptimePercent;
  final double uptimeRatio;
  final double? apr;
  final String aprLabel;
  final String sharesLabel;
  final String lowerName;
  final String lowerProducer;
}

/// Mobile adaptation of the Syrius Staking, Pillars Delegation, and Plasma
/// workspaces using the exact Syrius redesign components.
class MobileEarnTab extends StatefulWidget {
  /// Creates a [MobileEarnTab].
  const MobileEarnTab({
    required this.network,
    this.initialSection = MobileEarnSection.staking,
    this.sectionRequestNonce = 0,
    this.stakesBloc,
    this.uncollectedStakingRewardsBloc,
    this.stakingRewardsHistoryBloc,
    this.cancelStakeBloc,
    this.pillarsBloc,
    this.uncollectedPillarRewardsBloc,
    this.pillarRewardsHistoryBloc,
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

  /// Monotonic counter incremented by the parent shell whenever an explicit
  /// shortcut (such as Wallet -> Plasma) requests [initialSection], so
  /// repeated shortcut activations switch back even if [initialSection] did
  /// not change.
  final int sectionRequestNonce;

  /// Optional test override for [StakesBloc].
  final StakesBloc? stakesBloc;

  /// Optional test override for [UncollectedStakingRewardsBloc].
  final UncollectedStakingRewardsBloc? uncollectedStakingRewardsBloc;

  /// Optional test override for [StakingRewardsHistoryBloc].
  final StakingRewardsHistoryBloc? stakingRewardsHistoryBloc;

  /// Optional test override for [CancelStakeBloc].
  final CancelStakeBloc? cancelStakeBloc;

  /// Optional test override for [PillarsBloc].
  final PillarsBloc? pillarsBloc;

  /// Optional test override for [UncollectedPillarRewardsBloc].
  final UncollectedPillarRewardsBloc? uncollectedPillarRewardsBloc;

  /// Optional test override for [PillarRewardsHistoryBloc].
  final PillarRewardsHistoryBloc? pillarRewardsHistoryBloc;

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
  String? _lastNetworkKey;

  @override
  void didUpdateWidget(covariant MobileEarnTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialSection != widget.initialSection ||
        oldWidget.sectionRequestNonce != widget.sectionRequestNonce) {
      _section = widget.initialSection;
    }
  }

  T? _tryReadAncestorBloc<T extends Object>(BuildContext context) {
    try {
      return context.read<T>();
    } on Object {
      return null;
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
    widget.stakingRewardsHistoryBloc?.add(FetchRequestData(address: address));
    widget.pillarsBloc?.add(const InfiniteListRefreshRequested());
    widget.uncollectedPillarRewardsBloc?.add(
      FetchRequestData(address: address),
    );
    widget.pillarRewardsHistoryBloc?.add(FetchRequestData(address: address));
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
      _lastNetworkKey = null;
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
    final String networkKey =
        '${widget.network.rpcUrl}|${widget.network.chainId}';
    final bool addressChanged =
        _lastAddressString != null && _lastAddressString != addressString;
    final bool networkChanged =
        _lastNetworkKey != null && _lastNetworkKey != networkKey;
    if (addressChanged || networkChanged) {
      _refreshInjectedBlocsForAddress(address);
    }
    _lastAddressString = addressString;
    _lastNetworkKey = networkKey;

    return MultiBlocProvider(
      key: ValueKey<String>(
        'mobile_earn_providers_${addressString}_$networkKey',
      ),
      providers: <SingleChildWidget>[
        _provideOrCreate<StakesBloc>(
          widget.stakesBloc,
          (_) =>
              StakesBloc(zenon: zenon!)
                ..add(InfiniteListRefreshRequested(address: address)),
        ),
        _provideOrCreate<UncollectedStakingRewardsBloc>(
          widget.uncollectedStakingRewardsBloc ??
              _tryReadAncestorBloc<UncollectedStakingRewardsBloc>(context),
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
          (_) =>
              // Load every pillar at once: the APR estimate needs network
              // totals, and search and sorting only cover loaded pillars.
              PillarsBloc(zenon: zenon!, pageSize: rpcMaxPageSize)
                ..add(const InfiniteListRefreshRequested()),
        ),
        _provideOrCreate<UncollectedPillarRewardsBloc>(
          widget.uncollectedPillarRewardsBloc ??
              _tryReadAncestorBloc<UncollectedPillarRewardsBloc>(context),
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
        network: widget.network,
        address: address,
        section: _section,
        onSectionChanged: (MobileEarnSection next) {
          setState(() => _section = next);
        },
        nowProvider: widget.nowProvider ?? DateTime.now,
        stakingRewardsHistoryBloc: widget.stakingRewardsHistoryBloc,
        pillarRewardsHistoryBloc: widget.pillarRewardsHistoryBloc,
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
    required this.network,
    required this.address,
    required this.section,
    required this.onSectionChanged,
    required this.nowProvider,
    this.stakingRewardsHistoryBloc,
    this.pillarRewardsHistoryBloc,
    super.key,
  });

  final WalletNetwork network;
  final Address address;
  final MobileEarnSection section;
  final ValueChanged<MobileEarnSection> onSectionChanged;
  final DateTime Function() nowProvider;
  final StakingRewardsHistoryBloc? stakingRewardsHistoryBloc;
  final PillarRewardsHistoryBloc? pillarRewardsHistoryBloc;

  @override
  State<_MobileEarnBody> createState() => _MobileEarnBodyState();
}

class _MobileEarnBodyState extends State<_MobileEarnBody>
    with WidgetsBindingObserver {
  static final NumberFormat _stakeAmountFormat = NumberFormat('#,##0.####');
  static final NumberFormat _pillarAmountFormat = NumberFormat('#,##0.###');
  static final NumberFormat _compactWeightFormat = NumberFormat.compact();
  static final NumberFormat _intFormat = NumberFormat.decimalPattern();
  static const double _loadMoreScrollThresholdPx = 160;
  static const Duration _maxExpirationTimerStep = Duration(hours: 24);

  final TextEditingController _stakeAmountController = TextEditingController();
  final TextEditingController _pillarSearchController = TextEditingController();
  final TextEditingController _fuseAmountController = TextEditingController();
  final TextEditingController _beneficiaryController = TextEditingController();

  bool _showCreateStakeDrawer = false;
  int _selectedStakeMonths = 6;
  bool _showFuseDrawer = false;
  bool _useCustomBeneficiary = false;
  late String _selectedBeneficiary = widget.address.toString();
  _MobilePillarSortField _pillarSortField = _MobilePillarSortField.weight;

  _EarnSendAction? _activeSendAction;
  Hash? _cancellingStakeId;
  String? _delegatingPillarName;
  Hash? _cancellingPlasmaId;
  final Set<Hash> _selectedFusionIds = <Hash>{};
  bool _batchCancellingPlasma = false;
  StreamSubscription<CancelPlasmaState>? _batchCancelSub;
  Completer<CancelPlasmaState?>? _batchCancelCompleter;

  List<StakeEntry>? _lastRequestedStakesData;
  List<PillarInfo>? _lastRequestedPillarsData;
  List<FusionEntryWrapper>? _lastRequestedPlasmaData;

  Timer? _stakeExpirationTimer;
  DateTime? _scheduledStakeExpiration;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _beneficiaryController.text = _selectedBeneficiary;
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
    unawaited(_batchCancelSub?.cancel());
    _batchCancelSub = null;
    final Completer<CancelPlasmaState?>? pendingCompleter =
        _batchCancelCompleter;
    _batchCancelCompleter = null;
    if (pendingCompleter != null && !pendingCompleter.isCompleted) {
      pendingCompleter.complete(null);
    }
    _stakeAmountController.dispose();
    _pillarSearchController.dispose();
    _fuseAmountController.dispose();
    _beneficiaryController.dispose();
    super.dispose();
  }

  String _formatStakeRaw(BigInt raw, int decimals, {required bool hidden}) {
    if (hidden) {
      return '••••';
    }
    final double val = double.tryParse(raw.addDecimals(decimals)) ?? 0;
    return _stakeAmountFormat.format(val);
  }

  T? _tryReadOptional<T extends Object>(BuildContext context) {
    try {
      return Provider.of<T>(context, listen: false);
    } on Object {
      return null;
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

  void _refreshBalances(BuildContext context) {
    final List<String> allAddresses = kDefaultAddressList
        .whereType<String>()
        .where((String a) => a.isNotEmpty)
        .toList(growable: false);
    if (allAddresses.isEmpty) {
      return;
    }
    final MultipleBalanceBloc? balanceBloc =
        _tryReadOptional<MultipleBalanceBloc>(context) ??
        (sl.isRegistered<MultipleBalanceBloc>()
            ? sl<MultipleBalanceBloc>()
            : null);
    balanceBloc?.add(MultipleBalanceFetch(addresses: allAddresses));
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

  Future<void> _confirmAndCancelStake(
    BuildContext context,
    StakeEntry entry,
  ) async {
    final bool? confirmed = await showSyriusConfirmDialog(
      context: context,
      title: context.l10n.cancelAndWithdraw,
      description: context.l10n.cancelUnlockedStakeAndWithdrawZnn,
      confirmLabel: context.l10n.cancelAndWithdraw,
    );
    if (!context.mounted || !(confirmed ?? false)) {
      return;
    }
    setState(() => _cancellingStakeId = entry.id);
    context.read<CancelStakeBloc>().add(
      CancelStakeRequested(stakeHash: entry.id),
    );
  }

  Future<void> _confirmAndUndelegate(
    BuildContext context,
    String pillarName,
  ) async {
    final bool? confirmed = await showSyriusConfirmDialog(
      context: context,
      title: context.l10n.undelegate,
      description: context.l10n.stopDelegatingToPillar(pillarName),
      confirmLabel: context.l10n.undelegate,
      destructive: true,
    );
    if (!context.mounted || !(confirmed ?? false)) {
      return;
    }
    context.read<UndelegateBloc>().add(
      UndelegateRequested(address: widget.address),
    );
  }

  Future<void> _confirmAndCancelPlasma(
    BuildContext context,
    Hash plasmaHash,
  ) async {
    final bool? confirmed = await showSyriusConfirmDialog(
      context: context,
      title: context.l10n.cancel,
      description: context.l10n.cancelPlasmaConfirmation,
      confirmLabel: context.l10n.cancel,
      destructive: true,
    );
    if (!context.mounted || !(confirmed ?? false)) {
      return;
    }
    setState(() => _cancellingPlasmaId = plasmaHash);
    context.read<CancelPlasmaBloc>().add(
      CancelPlasmaRequested(plasmaHash: plasmaHash),
    );
  }

  Future<void> _batchCancelSelectedPlasma(
    List<FusionEntryWrapper> revocableEntries,
  ) async {
    if (_batchCancellingPlasma) {
      return;
    }
    final List<Hash> targets = revocableEntries
        .where(
          (FusionEntryWrapper w) =>
              w.isRevocable && _selectedFusionIds.contains(w.fusionEntry.id),
        )
        .map((FusionEntryWrapper w) => w.fusionEntry.id)
        .toList(growable: false);
    if (targets.isEmpty) {
      return;
    }
    final bool? confirmed = await showSyriusConfirmDialog(
      context: context,
      title: context.l10n.cancelFusesCount(targets.length),
      description: context.l10n.cancelPlasmaConfirmation,
      confirmLabel: context.l10n.cancelFusesCount(targets.length),
      destructive: true,
    );
    if (!mounted || !(confirmed ?? false)) {
      return;
    }

    final CancelPlasmaBloc cancelBloc = context.read<CancelPlasmaBloc>();
    setState(() => _batchCancellingPlasma = true);
    int succeeded = 0;
    int failed = 0;

    try {
      for (final Hash target in targets) {
        if (!mounted) {
          break;
        }
        final Completer<CancelPlasmaState?> completer =
            Completer<CancelPlasmaState?>();
        _batchCancelCompleter = completer;
        await _batchCancelSub?.cancel();
        _batchCancelSub = cancelBloc.stream.listen((CancelPlasmaState s) {
          if (s is CancelPlasmaDone || s is CancelPlasmaFailure) {
            if (!completer.isCompleted) {
              completer.complete(s);
            }
          }
        });
        setState(() => _cancellingPlasmaId = target);
        cancelBloc.add(CancelPlasmaRequested(plasmaHash: target));
        final CancelPlasmaState? outcome = await completer.future;
        await _batchCancelSub?.cancel();
        _batchCancelSub = null;
        _batchCancelCompleter = null;
        if (outcome is CancelPlasmaDone) {
          succeeded += 1;
          _selectedFusionIds.remove(target);
        } else if (outcome is CancelPlasmaFailure) {
          failed += 1;
        } else {
          break;
        }
      }
      if (mounted) {
        if (succeeded > 0) {
          context.read<FusedPlasmaBloc>().add(
            InfiniteListRefreshRequested(address: widget.address),
          );
          _refreshPlasmaStats(context);
          _refreshBalances(context);
        }
        if (failed > 0) {
          final String msg = succeeded > 0
              ? context.l10n.cancelledOfTotalFusesFailed(
                  succeeded,
                  targets.length,
                  failed,
                )
              : context.l10n.failedToCancelFusesCount(failed);
          _showEarnErrorSnackBar(context, msg);
        } else if (succeeded > 0) {
          _showEarnErrorSnackBar(
            context,
            context.l10n.cancelledFusesCount(succeeded),
          );
        }
      }
    } finally {
      await _batchCancelSub?.cancel();
      _batchCancelSub = null;
      _batchCancelCompleter = null;
      if (mounted) {
        setState(() {
          _batchCancellingPlasma = false;
          _cancellingPlasmaId = null;
        });
      }
    }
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
              _refreshBalances(context);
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
              _refreshBalances(context);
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
              _refreshBalances(context);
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
            if (_batchCancellingPlasma) {
              return;
            }
            if (state is CancelPlasmaDone) {
              setState(() => _cancellingPlasmaId = null);
              context.read<FusedPlasmaBloc>().add(
                InfiniteListRefreshRequested(address: widget.address),
              );
              _refreshPlasmaStats(context);
              _refreshBalances(context);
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
      child: Selector<AppUiPreferencesNotifier, bool>(
        selector: (_, AppUiPreferencesNotifier prefs) => prefs.hideBalances,
        builder: (BuildContext context, bool hideBalances, _) {
          return Column(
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
                  MobileEarnSection.staking => _buildStakingSection(
                    context,
                    hideBalances: hideBalances,
                  ),
                  MobileEarnSection.pillars => _buildPillarsSection(
                    context,
                    hideBalances: hideBalances,
                  ),
                  MobileEarnSection.plasma => _buildPlasmaSection(
                    context,
                    hideBalances: hideBalances,
                  ),
                },
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildStakingRewardsChartCard(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required bool hideBalances,
  }) {
    if (hideBalances) {
      return const SizedBox.shrink();
    }
    final StakingRewardsHistoryBloc? historyBloc =
        widget.stakingRewardsHistoryBloc ??
        _tryReadOptional<StakingRewardsHistoryBloc>(context);
    if (historyBloc == null) {
      return const SizedBox.shrink();
    }
    return BlocBuilder<
      StakingRewardsHistoryBloc,
      FetchState<RewardHistoryList>
    >(
      bloc: historyBloc,
      builder: (BuildContext context, FetchState<RewardHistoryList> state) {
        if (state is! FetchPopulated<RewardHistoryList> ||
            state.data.list.isEmpty ||
            !_isFetchStateMatchingAddress(historyBloc, widget.address)) {
          return const SizedBox.shrink();
        }
        return Padding(
          padding: const EdgeInsets.only(top: 12),
          child: SyriusCard(
            key: const Key('mobile_staking_rewards_chart'),
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text(
                  context.l10n.rewards.toUpperCase(),
                  style: tokens.microLabelStyle(),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 150,
                  child: _MobileRewardsChart(
                    rewardsHistoryList: state.data,
                    includeZnn: false,
                    includeQsr: true,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildPillarRewardsChartCard(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required bool hideBalances,
  }) {
    if (hideBalances) {
      return const SizedBox.shrink();
    }
    final PillarRewardsHistoryBloc? historyBloc =
        widget.pillarRewardsHistoryBloc ??
        _tryReadOptional<PillarRewardsHistoryBloc>(context);
    if (historyBloc == null) {
      return const SizedBox.shrink();
    }
    return BlocBuilder<PillarRewardsHistoryBloc, FetchState<RewardHistoryList>>(
      bloc: historyBloc,
      builder: (BuildContext context, FetchState<RewardHistoryList> state) {
        if (state is! FetchPopulated<RewardHistoryList> ||
            state.data.list.isEmpty ||
            !_isFetchStateMatchingAddress(historyBloc, widget.address)) {
          return const SizedBox.shrink();
        }
        return Padding(
          padding: const EdgeInsets.only(top: 10),
          child: SyriusCard(
            key: const Key('mobile_pillar_rewards_chart'),
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text(
                  context.l10n.rewards.toUpperCase(),
                  style: tokens.microLabelStyle(),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 150,
                  child: _MobileRewardsChart(
                    rewardsHistoryList: state.data,
                    includeZnn: true,
                    includeQsr: false,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildStakingSection(
    BuildContext context, {
    required bool hideBalances,
  }) {
    final SyriusThemeTokens tokens = context.syriusTheme;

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
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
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
                                  hidden: hideBalances,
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
                                  hidden: hideBalances,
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
                      hideBalances: hideBalances,
                      isActionBusy: isActionBusy,
                      isSubmittingStake:
                          isSending &&
                          _activeSendAction == _EarnSendAction.stake,
                    ),
                  ],
                  _buildStakingRewardsChartCard(
                    context,
                    tokens,
                    hideBalances: hideBalances,
                  ),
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
                              stakes[i],
                              hideBalances: hideBalances,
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
    required bool hideBalances,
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
    final DateTime unlockDate = widget.nowProvider().add(
      Duration(seconds: stakeDurationForMonths(_selectedStakeMonths)),
    );
    final String unlockDateText = DateFormat('d MMM yyyy').format(unlockDate);
    final String availableFormatted = _formatStakeRaw(
      availableZnn,
      kZnnCoin.decimals,
      hidden: hideBalances,
    );
    final String availableLabel =
        '${context.l10n.available}: $availableFormatted ${kZnnCoin.symbol}';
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
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  context.l10n.stakingDuration.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tokens.microLabelStyle(),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  availableLabel,
                  key: const Key('mobile_stake_available_znn'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tokens.monoStyle(
                    fontSize: 11.5,
                    color: tokens.textSecondary,
                  ),
                ),
              ),
            ],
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
          const SizedBox(height: 8),
          Text(
            '${context.l10n.unlocks}: $unlockDateText',
            key: const Key('mobile_stake_unlock_date'),
            style: tokens.monoStyle(fontSize: 11.5, color: tokens.textMuted),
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
    StakeEntry entry, {
    required bool hideBalances,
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
      hidden: hideBalances,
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
                  : () => unawaited(_confirmAndCancelStake(context, entry)),
            ),
          ],
        ],
      ),
    );
  }

  List<_PreparedMobilePillar> _prepareAndSortPillars(
    List<PillarInfo> allPillars, {
    required bool hasCompleteNetworkTotals,
    required String query,
  }) {
    BigInt totalWeight = BigInt.zero;
    int totalProducedMomentums = 0;
    if (hasCompleteNetworkTotals) {
      for (final PillarInfo p in allPillars) {
        totalWeight += p.weight;
        totalProducedMomentums += p.producedMomentums;
      }
    }

    final List<_PreparedMobilePillar> prepared =
        List<_PreparedMobilePillar>.generate(allPillars.length, (int i) {
          final PillarInfo p = allPillars[i];
          final double uptimeRatio =
              p.expectedMomentums > 0 && p.producedMomentums >= 0
              ? p.producedMomentums / p.expectedMomentums
              : 0;
          final int uptimePercent = computeMomentumUptimePercentage(
            p.producedMomentums,
            p.expectedMomentums,
          );
          final double? apr = hasCompleteNetworkTotals
              ? estimatePillarDelegationApr(
                  pillar: p,
                  totalWeight: totalWeight,
                  totalProducedMomentums: totalProducedMomentums,
                )
              : null;
          final String aprLabel = apr == null
              ? '—'
              : apr <= 0.05
              ? '0%'
              : '${apr.toStringAsFixed(1)}%';
          final double weightVal =
              double.tryParse(p.weight.addDecimals(kZnnCoin.decimals)) ?? 0;
          final String producerAddress = p.producerAddress.toString();
          return _PreparedMobilePillar(
            pillar: p,
            rank: p.rank + 1,
            weightLabel:
                '${_compactWeightFormat.format(weightVal)} ${kZnnCoin.symbol}',
            uptimePercent: uptimePercent,
            uptimeRatio: uptimeRatio,
            apr: apr,
            aprLabel: aprLabel,
            sharesLabel:
                '${p.giveMomentumRewardPercentage}% / '
                '${p.giveDelegateRewardPercentage}%',
            lowerName: p.name.toLowerCase(),
            lowerProducer: producerAddress.toLowerCase(),
          );
        });

    switch (_pillarSortField) {
      case _MobilePillarSortField.weight:
        prepared.sort(
          (_PreparedMobilePillar a, _PreparedMobilePillar b) =>
              b.pillar.weight.compareTo(a.pillar.weight),
        );
      case _MobilePillarSortField.apr:
        prepared.sort((_PreparedMobilePillar a, _PreparedMobilePillar b) {
          final int cmp = (b.apr ?? -1).compareTo(a.apr ?? -1);
          return cmp != 0 ? cmp : b.pillar.weight.compareTo(a.pillar.weight);
        });
      case _MobilePillarSortField.uptime:
        prepared.sort((_PreparedMobilePillar a, _PreparedMobilePillar b) {
          final int cmp = b.uptimeRatio.compareTo(a.uptimeRatio);
          return cmp != 0 ? cmp : b.pillar.weight.compareTo(a.pillar.weight);
        });
      case _MobilePillarSortField.name:
        prepared.sort(
          (_PreparedMobilePillar a, _PreparedMobilePillar b) =>
              a.lowerName.compareTo(b.lowerName),
        );
    }

    if (query.isEmpty) {
      return prepared;
    }
    return prepared
        .where(
          (_PreparedMobilePillar e) =>
              e.lowerName.contains(query) || e.lowerProducer.contains(query),
        )
        .toList(growable: false);
  }

  Future<void> _showPillarDetailsSheet(
    BuildContext context,
    _PreparedMobilePillar entry, {
    required bool isDelegated,
    required bool canDelegate,
  }) async {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final PillarInfo pillar = entry.pillar;
    final DelegationBloc delegationBloc = context.read<DelegationBloc>();
    final UndelegateBloc undelegateBloc = context.read<UndelegateBloc>();
    final SendTransactionBloc sendTxBloc = context.read<SendTransactionBloc>();
    final DelegationStatsBloc delStatsBloc = context
        .read<DelegationStatsBloc>();
    final MultipleBalanceBloc? balanceBloc =
        _tryReadOptional<MultipleBalanceBloc>(context);
    final String? preferredExplorer =
        _tryReadOptional<AppUiPreferencesNotifier>(context)?.selectedExplorer;
    final String explorerBase =
        getChainIdentifier() == kChainIdDefaultValue &&
            preferredExplorer != null &&
            preferredExplorer.isNotEmpty
        ? preferredExplorer
        : widget.network.explorerUrl;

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
        return MultiBlocProvider(
          providers: <SingleChildWidget>[
            BlocProvider<DelegationBloc>.value(value: delegationBloc),
            BlocProvider<UndelegateBloc>.value(value: undelegateBloc),
            BlocProvider<SendTransactionBloc>.value(value: sendTxBloc),
            BlocProvider<DelegationStatsBloc>.value(value: delStatsBloc),
            if (balanceBloc != null)
              BlocProvider<MultipleBalanceBloc>.value(value: balanceBloc),
          ],
          child: _PowStatusBuilder(
            builder: (
              BuildContext liveContext, {
              required bool isPowGenerating,
            }) {
              final FetchState<DelegationInfo> liveDelState = liveContext
                  .watch<DelegationStatsBloc>()
                  .state;
              final bool liveIsDelegated =
                  liveDelState is FetchPopulated<DelegationInfo> &&
                      _isFetchStateMatchingAddress(delStatsBloc, widget.address)
                  ? liveDelState.data.name == pillar.name
                  : isDelegated;
              final MultipleBalanceState? liveBalState = balanceBloc != null
                  ? liveContext.watch<MultipleBalanceBloc>().state
                  : null;
              final BigInt? liveZnnBalance =
                  liveBalState?.data?[widget.address.toString()]?.getBalance(
                    kZnnCoin.tokenStandard,
                  );
              final bool liveCanDelegate = liveZnnBalance != null
                  ? canDelegateWithZnnBalance(liveZnnBalance)
                  : canDelegate;
              final bool liveIsBusy =
                  liveContext.watch<DelegationBloc>().state
                      is DelegationLoading ||
                  liveContext.watch<UndelegateBloc>().state
                      is UndelegateLoading ||
                  liveContext.watch<SendTransactionBloc>().state.status ==
                      SendTransactionStatus.loading ||
                  isPowGenerating;

              return SafeArea(
                top: false,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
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
                            child: Text(
                              '#${entry.rank} ${pillar.name}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                                color: tokens.textPrimary,
                              ),
                            ),
                          ),
                          if (liveIsDelegated)
                            SyriusStatusBadge(
                              label: liveContext.l10n.delegated,
                              tone: SyriusBadgeTone.success,
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      const SyriusDivider(),
                      const SizedBox(height: 12),
                      SyriusKeyValueRow(
                        label: liveContext.l10n.rank,
                        value: Text(
                          '#${entry.rank}',
                          style: tokens.monoStyle(color: tokens.textPrimary),
                        ),
                      ),
                      SyriusKeyValueRow(
                        label: liveContext.l10n.weight,
                        value: Text(
                          entry.weightLabel,
                          style: tokens.monoStyle(color: tokens.textPrimary),
                        ),
                      ),
                      SyriusKeyValueRow(
                        label: liveContext.l10n.uptime,
                        value: Text(
                          '${entry.uptimePercent}% '
                          '(${pillar.producedMomentums}/${pillar.expectedMomentums})',
                          style: tokens.monoStyle(color: tokens.textPrimary),
                        ),
                      ),
                      SyriusKeyValueRow(
                        label: liveContext.l10n.aprEst,
                        value: Text(
                          entry.aprLabel,
                          style: tokens.monoStyle(color: tokens.znnGreen),
                        ),
                      ),
                      SyriusKeyValueRow(
                        label: liveContext.l10n.momentums,
                        value: Text(
                          entry.sharesLabel,
                          style: tokens.monoStyle(color: tokens.textSecondary),
                        ),
                      ),
                      const SizedBox(height: 10),
                      _buildCopyableAddressRow(
                        liveContext,
                        tokens,
                        label: liveContext.l10n.producerAddress,
                        address: pillar.producerAddress.toString(),
                      ),
                      const SizedBox(height: 8),
                      _buildCopyableAddressRow(
                        liveContext,
                        tokens,
                        label: liveContext.l10n.pillarRewardAddress,
                        address: pillar.withdrawAddress.toString(),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: <Widget>[
                          if (explorerBase.isNotEmpty) ...<Widget>[
                            Expanded(
                              child: SyriusPillButton(
                                label: liveContext.l10n.explorer,
                                icon: Icons.open_in_new_rounded,
                                height: 42,
                                onPressed: () {
                                  final String normalized =
                                      explorerBase.endsWith('/')
                                      ? explorerBase.substring(
                                          0,
                                          explorerBase.length - 1,
                                        )
                                      : explorerBase;
                                  final String pillarSlug = Uri.encodeComponent(
                                    pillar.name,
                                  );
                                  unawaited(
                                    NavigationUtils.openUrl(
                                      '$normalized/pillar/$pillarSlug',
                                    ),
                                  );
                                },
                              ),
                            ),
                            const SizedBox(width: 8),
                          ],
                          Expanded(
                            child: SyriusGradientButton(
                              key: Key(
                                'mobile_pillar_sheet_delegate_${pillar.name}',
                              ),
                              label: liveIsDelegated
                                  ? liveContext.l10n.delegated
                                  : liveContext.l10n.delegateKey,
                              height: 42,
                              expanded: true,
                              onPressed:
                                  (liveIsDelegated ||
                                      liveIsBusy ||
                                      !liveCanDelegate)
                                  ? null
                                  : () {
                                      Navigator.of(sheetContext).pop();
                                      if (mounted) {
                                        setState(
                                          () => _delegatingPillarName =
                                              pillar.name,
                                        );
                                      }
                                      delegationBloc.add(
                                        DelegationRequested(
                                          address: widget.address,
                                          pillarName: pillar.name,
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
          ),
        );
      },
    );
  }

  Widget _buildCopyableAddressRow(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required String label,
    required String address,
  }) {
    return Row(
      children: <Widget>[
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(label.toUpperCase(), style: tokens.microLabelStyle()),
              const SizedBox(height: 2),
              Text(
                address,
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
        IconButton(
          visualDensity: VisualDensity.compact,
          iconSize: 17,
          color: tokens.textMuted,
          tooltip: context.l10n.copyAddress,
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: address));
            if (context.mounted) {
              ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                SnackBar(content: Text(context.l10n.addressCopied)),
              );
            }
          },
          icon: const Icon(Icons.copy_rounded),
        ),
      ],
    );
  }

  Widget _buildPillarsSection(
    BuildContext context, {
    required bool hideBalances,
  }) {
    final SyriusThemeTokens tokens = context.syriusTheme;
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
    final MultipleBalanceState? balState =
        _tryReadOptional<MultipleBalanceBloc>(context) != null
        ? context.watch<MultipleBalanceBloc>().state
        : null;
    final BigInt? znnBalance = balState?.data?[widget.address.toString()]
        ?.getBalance(kZnnCoin.tokenStandard);
    final bool canDelegate =
        znnBalance == null || canDelegateWithZnnBalance(znnBalance);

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
            final List<_PreparedMobilePillar> filtered = _prepareAndSortPillars(
              allPillars,
              hasCompleteNetworkTotals: state.hasReachedMax,
              query: query,
            );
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
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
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
                                value: hideBalances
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
                                        : () => unawaited(
                                            _confirmAndUndelegate(
                                              context,
                                              delInfo.name,
                                            ),
                                          ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                  _buildPillarRewardsChartCard(
                    context,
                    tokens,
                    hideBalances: hideBalances,
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    key: const Key('mobile_pillars_search_field'),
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
                  const SizedBox(height: 8),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: SyriusSegmentedControl<_MobilePillarSortField>(
                      key: const Key('mobile_pillars_sort_control'),
                      compact: true,
                      selected: _pillarSortField,
                      onChanged: (_MobilePillarSortField next) {
                        setState(() => _pillarSortField = next);
                      },
                      options: <SyriusSegmentOption<_MobilePillarSortField>>[
                        SyriusSegmentOption<_MobilePillarSortField>(
                          value: _MobilePillarSortField.weight,
                          label: context.l10n.weight,
                        ),
                        SyriusSegmentOption<_MobilePillarSortField>(
                          value: _MobilePillarSortField.apr,
                          label: context.l10n.aprEst,
                        ),
                        SyriusSegmentOption<_MobilePillarSortField>(
                          value: _MobilePillarSortField.uptime,
                          label: context.l10n.uptime,
                        ),
                        SyriusSegmentOption<_MobilePillarSortField>(
                          value: _MobilePillarSortField.name,
                          label: context.l10n.name,
                        ),
                      ],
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
                            isDelegated:
                                delInfo?.name == filtered[i].pillar.name,
                            canDelegate: canDelegate,
                            isActionBusy: isActionBusy,
                            isDelegatingThis:
                                isDelegating &&
                                _delegatingPillarName ==
                                    filtered[i].pillar.name,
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
    _PreparedMobilePillar entry, {
    required bool isDelegated,
    required bool canDelegate,
    required bool isActionBusy,
    required bool isDelegatingThis,
  }) {
    final PillarInfo pillar = entry.pillar;
    return InkWell(
      key: Key('mobile_pillar_row_${pillar.name}'),
      onTap: () => unawaited(
        _showPillarDetailsSheet(
          context,
          entry,
          isDelegated: isDelegated,
          canDelegate: canDelegate,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Text(
                        '#${entry.rank}',
                        style: tokens.monoStyle(
                          fontSize: 11.5,
                          color: tokens.textMuted,
                        ),
                      ),
                      const SizedBox(width: 6),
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
                    '${entry.weightLabel} · ${entry.uptimePercent}% · '
                    '${entry.aprLabel} · ${entry.sharesLabel}',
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
              onPressed: (isDelegated || isActionBusy || !canDelegate)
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
      ),
    );
  }

  int _readLastMomentumHeight(BuildContext context) {
    try {
      return context.read<FusedPlasmaBloc>().lastMomentumHeight ?? 0;
    } on Object {
      return 0;
    }
  }

  Widget _buildPlasmaSection(
    BuildContext context, {
    required bool hideBalances,
  }) {
    final SyriusThemeTokens tokens = context.syriusTheme;

    return _PowStatusBuilder(
      builder: (BuildContext context, {required bool isPowGenerating}) {
        final bool isFusing =
            context.watch<FusePlasmaBloc>().state is FusePlasmaLoading;
        final bool isCancellingPlasma =
            _batchCancellingPlasma ||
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
                final Set<Hash> revocableIds = entries
                    .where((FusionEntryWrapper w) => w.isRevocable)
                    .map((FusionEntryWrapper w) => w.fusionEntry.id)
                    .toSet();
                _selectedFusionIds.removeWhere(
                  (Hash id) => !revocableIds.contains(id),
                );
                final int lastMomentumHeight = _readLastMomentumHeight(context);
                final PlasmaInfoWrapper? currentPlasmaInfo = _findCurrentPlasma(
                  context,
                );
                final int plasmaVal =
                    currentPlasmaInfo?.plasmaInfo.currentPlasma ?? 0;
                final int maxPlasma = math.max(
                  currentPlasmaInfo?.plasmaInfo.maxPlasma ??
                      kPlasmaHighThreshold,
                  1,
                );
                final double progress = (plasmaVal / maxPlasma).clamp(0.0, 1.0);
                final BigInt fusedQsr =
                    currentPlasmaInfo?.plasmaInfo.qsrAmount ?? BigInt.zero;
                final int sendsEst = plasmaVal ~/ minPlasmaAmount.toInt();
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
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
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
                                      value: hideBalances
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
                          hideBalances: hideBalances,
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
                                10,
                                12,
                                10,
                              ),
                              child: Row(
                                children: <Widget>[
                                  Expanded(
                                    child: Text(
                                      context.l10n.fusedPlasmaTitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600,
                                        color: tokens.textPrimary,
                                      ),
                                    ),
                                  ),
                                  if (_selectedFusionIds
                                      .isNotEmpty) ...<Widget>[
                                    const SizedBox(width: 8),
                                    SyriusPillButton(
                                      key: const Key(
                                        'mobile_plasma_batch_cancel_button',
                                      ),
                                      label: context.l10n.cancelFusesCount(
                                        _selectedFusionIds.length,
                                      ),
                                      compact: true,
                                      destructive: true,
                                      isLoading: _batchCancellingPlasma,
                                      onPressed: isActionBusy
                                          ? null
                                          : () => unawaited(
                                              _batchCancelSelectedPlasma(
                                                entries,
                                              ),
                                            ),
                                    ),
                                  ],
                                ],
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
                                  entries[i],
                                  hideBalances: hideBalances,
                                  lastMomentumHeight: lastMomentumHeight,
                                  showSelectionCheckbox:
                                      revocableIds.length > 1,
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
    required bool hideBalances,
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
    final BigInt maxWholeQsr = truncateToWholeQsr(availableQsr);
    final List<String> walletAddresses = kDefaultAddressList
        .whereType<String>()
        .where((String a) => a.isNotEmpty)
        .toList();
    if (!walletAddresses.contains(widget.address.toString())) {
      walletAddresses.insert(0, widget.address.toString());
    }
    final String beneficiary = _useCustomBeneficiary
        ? _beneficiaryController.text.trim()
        : (walletAddresses.contains(_selectedBeneficiary)
              ? _selectedBeneficiary
              : widget.address.toString());
    final String? beneficiaryError =
        _useCustomBeneficiary && beneficiary.isNotEmpty
        ? InputValidators.checkAddress(beneficiary, l10n: context.l10n)
        : null;
    final String amountText = _fuseAmountController.text.trim();
    String? amountError;
    if (amountText.isNotEmpty) {
      if (!isIntegerQsrAmount(amountText)) {
        amountError = context.l10n.enterWholeNumberAmount;
      } else {
        amountError = InputValidators.correctValue(
          amountText,
          availableQsr,
          kQsrCoin.decimals,
          fuseMinQsrAmount,
          canBeEqualToMin: true,
          l10n: context.l10n,
        );
      }
    }
    final bool valid =
        amountText.isNotEmpty &&
        amountError == null &&
        beneficiaryError == null &&
        canFusePlasma(
          amountText: amountText,
          maxQsrBalance: availableQsr,
          beneficiaryAddress: beneficiary,
        );

    return SyriusCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  context.l10n.fusePlasmaTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: tokens.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  '${context.l10n.available}: '
                  '${_formatStakeRaw(
                    availableQsr,
                    kQsrCoin.decimals,
                    hidden: hideBalances,
                  )} ${kQsrCoin.symbol}',
                  key: const Key('mobile_fuse_available_qsr'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tokens.monoStyle(
                    fontSize: 11.5,
                    color: tokens.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: <Widget>[
              Text(
                context.l10n.beneficiary.toUpperCase(),
                style: tokens.microLabelStyle(),
              ),
              SyriusGhostButton(
                key: const Key('mobile_fuse_toggle_custom_beneficiary'),
                label: _useCustomBeneficiary
                    ? context.l10n.thisAddress
                    : context.l10n.anotherAddress,
                fontSize: 11.5,
                onPressed: isActionBusy
                    ? null
                    : () => setState(() {
                        _useCustomBeneficiary = !_useCustomBeneficiary;
                        if (!_useCustomBeneficiary) {
                          _selectedBeneficiary = widget.address.toString();
                        } else {
                          _beneficiaryController.clear();
                        }
                      }),
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (_useCustomBeneficiary)
            TextField(
              key: const Key('mobile_fuse_beneficiary_field'),
              controller: _beneficiaryController,
              style: tokens.monoStyle(
                fontSize: 12.5,
                color: tokens.textPrimary,
              ),
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                filled: true,
                fillColor: tokens.surfaceElevated,
                hintText: context.l10n.beneficiaryAddress,
                errorText: beneficiaryError,
                errorMaxLines: 2,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            )
          else
            DropdownButtonFormField<String>(
              key: const Key('mobile_fuse_beneficiary_dropdown'),
              initialValue: walletAddresses.contains(_selectedBeneficiary)
                  ? _selectedBeneficiary
                  : walletAddresses.first,
              isExpanded: true,
              dropdownColor: tokens.surfaceElevated,
              decoration: InputDecoration(
                filled: true,
                fillColor: tokens.surfaceElevated,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              items: walletAddresses
                  .map(
                    (String addr) => DropdownMenuItem<String>(
                      value: addr,
                      child: Text(
                        '${ZenonAddressUtils.getLabel(addr)} '
                        '(${WalletUtils.shortenAddress(addr)})',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: tokens.textPrimary,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  )
                  .toList(growable: false),
              onChanged: isActionBusy
                  ? null
                  : (String? value) {
                      if (value != null) {
                        setState(() => _selectedBeneficiary = value);
                      }
                    },
            ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('mobile_fuse_amount_field'),
            controller: _fuseAmountController,
            keyboardType: TextInputType.number,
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
              suffixIcon: TextButton(
                key: const Key('mobile_fuse_max_button'),
                onPressed: maxWholeQsr >= fuseMinQsrAmount && !isActionBusy
                    ? () {
                        setState(() {
                          _fuseAmountController.text = maxWholeQsr.addDecimals(
                            kQsrCoin.decimals,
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
            key: const Key('mobile_plasma_fuse_submit_button'),
            label: context.l10n.fuse,
            height: 42,
            expanded: true,
            isLoading: isFusing,
            onPressed: valid && !isActionBusy
                ? () {
                    context.read<FusePlasmaBloc>().add(
                      FusePlasmaRequested(
                        beneficiaryAddress: beneficiary,
                        amount: amountText.extractDecimals(kQsrCoin.decimals),
                        fromAddress: widget.address,
                      ),
                    );
                  }
                : null,
          ),
        ],
      ),
    );
  }

  String _formatCountdown(int seconds) {
    if (seconds <= 0) {
      return '<1m';
    }
    final int hours = seconds ~/ 3600;
    final int minutes = (seconds % 3600) ~/ 60;
    if (hours > 0) {
      return '${hours}h ${minutes}m';
    }
    if (minutes > 0) {
      return '${minutes}m';
    }
    return '${seconds}s';
  }

  Widget _buildFusionRow(
    BuildContext context,
    SyriusThemeTokens tokens,
    FusionEntryWrapper wrapper, {
    required bool hideBalances,
    required int lastMomentumHeight,
    required bool showSelectionCheckbox,
    required bool isActionBusy,
    required bool isCancellingThis,
  }) {
    final FusionEntry entry = wrapper.fusionEntry;
    final String formattedQsr = entry.qsrAmount.addDecimals(kQsrCoin.decimals);
    final String qsrText = hideBalances
        ? '•••• ${kQsrCoin.symbol}'
        : '$formattedQsr ${kQsrCoin.symbol}';
    final String beneficiaryStr = entry.beneficiary.toString();
    final bool isSelf = beneficiaryStr == widget.address.toString();
    final String beneficiaryLabel = isSelf
        ? context.l10n.thisAddress
        : ZenonAddressUtils.getLabel(beneficiaryStr);
    final int countdownSec = (!wrapper.isRevocable && lastMomentumHeight > 0)
        ? computeFusionCountdownSeconds(
            lastMomentumHeight: lastMomentumHeight,
            expirationHeight: entry.expirationHeight,
          )
        : 0;
    final String lockLabel = wrapper.isRevocable
        ? context.l10n.cancelable
        : (countdownSec > 0
              ? '~${_formatCountdown(countdownSec)} '
                    '(#${entry.expirationHeight})'
              : '#${entry.expirationHeight}');
    final bool isSelected = _selectedFusionIds.contains(entry.id);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      child: Row(
        children: <Widget>[
          if (showSelectionCheckbox && wrapper.isRevocable) ...<Widget>[
            Checkbox(
              key: Key('mobile_select_plasma_${entry.id}'),
              value: isSelected,
              visualDensity: VisualDensity.compact,
              onChanged: isActionBusy
                  ? null
                  : (bool? checked) {
                      setState(() {
                        if (checked ?? false) {
                          _selectedFusionIds.add(entry.id);
                        } else {
                          _selectedFusionIds.remove(entry.id);
                        }
                      });
                    },
            ),
            const SizedBox(width: 2),
          ],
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
                const SizedBox(height: 2),
                Text(
                  beneficiaryLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tokens.monoStyle(
                    fontSize: 11.5,
                    color: tokens.textMuted,
                  ),
                ),
                const SizedBox(height: 4),
                SyriusStatusBadge(
                  label: lockLabel,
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
                  : () =>
                        unawaited(_confirmAndCancelPlasma(context, entry.id)),
            ),
          ],
        ],
      ),
    );
  }
}

class _MobileRewardsChart extends StatelessWidget {
  const _MobileRewardsChart({
    required this.rewardsHistoryList,
    required this.includeZnn,
    required this.includeQsr,
  });

  final RewardHistoryList rewardsHistoryList;
  final bool includeZnn;
  final bool includeQsr;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final ThemeData baseTheme = Theme.of(context);
    final List<RewardHistoryEntry> ordered = rewardsHistoryList.list.reversed
        .toList();
    const double maxX = kStandardChartNumDays - 1;
    final int latestEpoch = ordered.last.epoch;
    final List<RewardHistoryEntry> windowed = ordered
        .where((RewardHistoryEntry e) => latestEpoch - e.epoch <= maxX.toInt())
        .toList(growable: false);
    final List<RewardHistoryEntry> chartEntries = windowed.isNotEmpty
        ? windowed
        : <RewardHistoryEntry>[ordered.last];

    BigInt maxZnn = chartEntries.first.znnAmount;
    BigInt maxQsr = chartEntries.first.qsrAmount;
    for (final RewardHistoryEntry e in chartEntries) {
      if (e.znnAmount > maxZnn) {
        maxZnn = e.znnAmount;
      }
      if (e.qsrAmount > maxQsr) {
        maxQsr = e.qsrAmount;
      }
    }
    final num maxZnnNum = includeZnn
        ? maxZnn.addDecimals(coinDecimals).toNum()
        : 0;
    final num maxQsrNum = includeQsr
        ? maxQsr.addDecimals(coinDecimals).toNum()
        : 0;
    final num maxVal = math.max(maxZnnNum, maxQsrNum);
    final TextStyle axisStyle = tokens.monoStyle(
      fontSize: 10.5,
      color: tokens.textMuted,
    );

    double spotX(RewardHistoryEntry entry) =>
        (maxX - (latestEpoch - entry.epoch)).clamp(0.0, maxX);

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
            if (includeZnn)
              StandardLineChartBarData(
                color: tokens.znnInk,
                spots: chartEntries
                    .map(
                      (RewardHistoryEntry e) => FlSpot(
                        spotX(e),
                        e.znnAmount
                            .addDecimals(coinDecimals)
                            .toNum()
                            .toDouble(),
                      ),
                    )
                    .toList(growable: false),
              ),
            if (includeQsr)
              StandardLineChartBarData(
                color: tokens.qsrInk,
                spots: chartEntries
                    .map(
                      (RewardHistoryEntry e) => FlSpot(
                        spotX(e),
                        e.qsrAmount
                            .addDecimals(coinDecimals)
                            .toNum()
                            .toDouble(),
                      ),
                    )
                    .toList(growable: false),
              ),
          ],
          lineBarDotSymbol: includeZnn && !includeQsr
              ? kZnnCoin.symbol
              : (!includeZnn && includeQsr ? kQsrCoin.symbol : ''),
          titlesReferenceDate: DateTime.fromMillisecondsSinceEpoch(
            genesisTimestamp * 1000,
          ).add(Duration(days: latestEpoch + 1)),
        ),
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
