import 'dart:async';
import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/foundation.dart';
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

final NumberFormat _kIntFormat = NumberFormat.decimalPattern();
final NumberFormat _kCompactFormat = NumberFormat.compact();
final NumberFormat _kAmountFormat = NumberFormat('#,##0.###');

String _formatRawAmount(BigInt raw, int decimals) {
  final String s = raw.addDecimals(decimals);
  final double? n = double.tryParse(s);
  return n != null ? _kAmountFormat.format(n) : s;
}

String _formatCooldownText(BuildContext context, int seconds) {
  final int days = seconds ~/ 86400;
  final int hours = (seconds % 86400) ~/ 3600;
  if (days > 0) {
    return context.l10n.inDaysAndHours(days, hours);
  }
  return context.l10n.inHours(hours > 0 ? hours : 1);
}

String _formatAgeText(BuildContext context, int timestampSec) {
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

String _shortenAddress(String address) {
  if (address.length <= 14) {
    return address;
  }
  return '${address.substring(0, 6)}...'
      '${address.substring(address.length - 4)}';
}

bool _isPillarProducing(PillarInfo p) =>
    p.producedMomentums > 0 || p.expectedMomentums == 0;

PillarInfo? _resolveOwnedPillar(
  FetchState<List<PillarInfo>> ownedState, {
  required String? pendingRegisteredPillarName,
  required String? expandedPillarName,
}) {
  if (ownedState is! FetchPopulated<List<PillarInfo>> ||
      ownedState.data.isEmpty) {
    return null;
  }
  if (pendingRegisteredPillarName != null) {
    for (final PillarInfo item in ownedState.data) {
      if (item.name == pendingRegisteredPillarName) {
        return item;
      }
    }
    return null;
  }
  return ownedState.data.firstWhere(
    (PillarInfo item) => item.name == expandedPillarName,
    orElse: () => ownedState.data.first,
  );
}

class _NodesWorkspaceViewState extends State<NodesWorkspaceView> {
  late final PillarsBloc _pillarsBloc;
  late final UncollectedPillarRewardsBloc _uncollectedPillarBloc;
  late final DelegationBloc _delegationBloc;
  late final UndelegateBloc _undelegateBloc;
  late final SendTransactionBloc _sendTransactionBloc;
  late final CreatePillarQsrInfoBloc _pillarQsrInfoBloc;
  late final PillarDepositQsrBloc _pillarDepositQsrBloc;
  late final PillarWithdrawQsrBloc _pillarWithdrawQsrBloc;

  // Lazily initialized only when the user opens/switches to the Sentinels
  // sub-tab so the default Pillars tab performs zero Sentinel RPCs.
  SentinelsBloc? _sentinelsBloc;
  SentinelsByOwnerBloc? _sentinelsByOwnerBloc;
  UncollectedSentinelRewardsBloc? _uncollectedSentinelBloc;
  CreateSentinelQsrInfoBloc? _sentinelQsrInfoBloc;
  SentinelDepositQsrBloc? _sentinelDepositQsrBloc;
  SentinelWithdrawQsrBloc? _sentinelWithdrawQsrBloc;
  RevokeSentinelBloc? _revokeSentinelBloc;
  StreamSubscription<SentinelDepositQsrState>? _sentinelDepositSub;
  StreamSubscription<SentinelWithdrawQsrState>? _sentinelWithdrawSub;
  StreamSubscription<RevokeSentinelState>? _revokeSentinelSub;

  SelectedAddressNotifier? _addressNotifier;
  AppUiPreferencesNotifier? _uiPrefsNotifier;
  FiatPriceService? _fiatPriceService;
  bool _fiatPollingAcquired = false;
  String? _lastAddress;
  String? _pillarQsrFetchedForAddress;

  late NodesSubTab _activeSubTab = widget.initialTab;
  bool _showMyPillarPanel = false;
  String? _pendingRegisteredPillarName;

  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  final ValueNotifier<bool> _hasSearchTextNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<String> _searchQueryNotifier = ValueNotifier<String>('');
  final ValueNotifier<_PillarSortField> _sortFieldNotifier =
      ValueNotifier<_PillarSortField>(_PillarSortField.weight);
  final ValueNotifier<String?> _expandedPillarNameNotifier =
      ValueNotifier<String?>(null);
  final ValueNotifier<String?> _delegatingPillarNameNotifier =
      ValueNotifier<String?>(null);
  final ValueNotifier<bool> _collectingNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<String?> _copiedKeyNotifier = ValueNotifier<String?>(
    null,
  );
  Timer? _copiedResetTimer;

  @override
  void initState() {
    super.initState();
    _lastAddress = kSelectedAddress;
    _searchController.addListener(_onSearchTextChanged);
    final Address address = Address.parse(kSelectedAddress!);
    _pillarsBloc = PillarsBloc(zenon: zenon!)
      ..add(const InfiniteListRequested());
    _uncollectedPillarBloc = UncollectedPillarRewardsBloc(zenon: zenon!)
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
    if (_activeSubTab == NodesSubTab.sentinels) {
      _ensureSentinelsInitialized();
    }
  }

  void _ensureSentinelsInitialized() {
    if (_sentinelsBloc != null) {
      return;
    }
    final Address address = Address.parse(kSelectedAddress!);
    _sentinelsBloc = SentinelsBloc(zenon: zenon!)
      ..add(const InfiniteListRequested());
    _sentinelsByOwnerBloc = SentinelsByOwnerBloc(zenon: zenon!)
      ..add(FetchRequestData(address: address));
    _uncollectedSentinelBloc = UncollectedSentinelRewardsBloc(zenon: zenon!)
      ..add(FetchRequestData(address: address));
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
    _sentinelDepositSub = _sentinelDepositQsrBloc!.stream.listen((
      SentinelDepositQsrState state,
    ) {
      if (!mounted) {
        return;
      }
      if (state is SentinelDepositQsrDone) {
        final String? addr = kSelectedAddress;
        if (addr != null) {
          _sentinelQsrInfoBloc!.add(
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
    });
    _sentinelWithdrawSub = _sentinelWithdrawQsrBloc!.stream.listen((
      SentinelWithdrawQsrState state,
    ) {
      if (!mounted) {
        return;
      }
      if (state is SentinelWithdrawQsrPopulated) {
        final String? addr = kSelectedAddress;
        if (addr != null) {
          _sentinelQsrInfoBloc!.add(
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
    });
    _revokeSentinelSub = _revokeSentinelBloc!.stream.listen((
      RevokeSentinelState state,
    ) {
      if (!mounted) {
        return;
      }
      if (state is RevokeSentinelDone) {
        final String? addr = kSelectedAddress;
        if (addr != null) {
          _sentinelsByOwnerBloc!.add(
            FetchRequestData(address: Address.parse(addr)),
          );
        }
        _sentinelsBloc!.add(const InfiniteListRefreshRequested());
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
    });
  }

  void _onSearchTextChanged() {
    final String raw = _searchController.text;
    final bool hasText = raw.isNotEmpty;
    if (_hasSearchTextNotifier.value != hasText) {
      _hasSearchTextNotifier.value = hasText;
    }
    final String normalized = raw.trim().toLowerCase();
    if (_searchQueryNotifier.value != normalized) {
      _searchQueryNotifier.value = normalized;
    }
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
    _sentinelsByOwnerBloc?.add(FetchRequestData(address: address));
    _uncollectedPillarBloc.add(FetchRequestData(address: address));
    _uncollectedSentinelBloc?.add(FetchRequestData(address: address));
    _tryRefreshAncestorBlocs(address);
    _expandedPillarNameNotifier.value = null;
    setState(() {
      _showMyPillarPanel = false;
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
    _copiedKeyNotifier.value = key;
    _copiedResetTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) {
        _copiedKeyNotifier.value = null;
      }
    });
  }

  void _switchSubTab(NodesSubTab next) {
    if (_activeSubTab == next) {
      return;
    }
    if (next == NodesSubTab.sentinels) {
      _ensureSentinelsInitialized();
    }
    setState(() => _activeSubTab = next);
  }

  void _toggleExpandPillar(String pillarName) {
    _expandedPillarNameNotifier.value =
        _expandedPillarNameNotifier.value == pillarName ? null : pillarName;
  }

  void _delegateToPillar(String pillarName) {
    _delegatingPillarNameNotifier.value = pillarName;
    _delegationBloc.add(
      DelegationRequested(
        address: Address.parse(kSelectedAddress!),
        pillarName: pillarName,
      ),
    );
  }

  @override
  void dispose() {
    _copiedResetTimer?.cancel();
    _addressNotifier?.removeListener(_onSelectedAddressChanged);
    _uiPrefsNotifier?.removeListener(_syncFiatPolling);
    _releaseFiatPolling();
    _searchController
      ..removeListener(_onSearchTextChanged)
      ..dispose();
    _searchFocusNode.dispose();
    _hasSearchTextNotifier.dispose();
    _searchQueryNotifier.dispose();
    _sortFieldNotifier.dispose();
    _expandedPillarNameNotifier.dispose();
    _delegatingPillarNameNotifier.dispose();
    _collectingNotifier.dispose();
    _copiedKeyNotifier.dispose();
    if (_sentinelDepositSub != null) {
      unawaited(_sentinelDepositSub!.cancel());
    }
    if (_sentinelWithdrawSub != null) {
      unawaited(_sentinelWithdrawSub!.cancel());
    }
    if (_revokeSentinelSub != null) {
      unawaited(_revokeSentinelSub!.cancel());
    }
    unawaited(_pillarsBloc.close());
    unawaited(_uncollectedPillarBloc.close());
    unawaited(_delegationBloc.close());
    unawaited(_undelegateBloc.close());
    unawaited(_sendTransactionBloc.close());
    unawaited(_pillarQsrInfoBloc.close());
    unawaited(_pillarDepositQsrBloc.close());
    unawaited(_pillarWithdrawQsrBloc.close());
    if (_sentinelsBloc != null) {
      unawaited(_sentinelsBloc!.close());
    }
    if (_sentinelsByOwnerBloc != null) {
      unawaited(_sentinelsByOwnerBloc!.close());
    }
    if (_uncollectedSentinelBloc != null) {
      unawaited(_uncollectedSentinelBloc!.close());
    }
    if (_sentinelQsrInfoBloc != null) {
      unawaited(_sentinelQsrInfoBloc!.close());
    }
    if (_sentinelDepositQsrBloc != null) {
      unawaited(_sentinelDepositQsrBloc!.close());
    }
    if (_sentinelWithdrawQsrBloc != null) {
      unawaited(_sentinelWithdrawQsrBloc!.close());
    }
    if (_revokeSentinelBloc != null) {
      unawaited(_revokeSentinelBloc!.close());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MultiBlocProvider(
      providers: <SingleChildWidget>[
        BlocProvider<PillarsBloc>.value(value: _pillarsBloc),
        BlocProvider<UncollectedPillarRewardsBloc>.value(
          value: _uncollectedPillarBloc,
        ),
        BlocProvider<DelegationBloc>.value(value: _delegationBloc),
        BlocProvider<UndelegateBloc>.value(value: _undelegateBloc),
        BlocProvider<SendTransactionBloc>.value(value: _sendTransactionBloc),
        BlocProvider<CreatePillarQsrInfoBloc>.value(value: _pillarQsrInfoBloc),
        BlocProvider<PillarDepositQsrBloc>.value(value: _pillarDepositQsrBloc),
        BlocProvider<PillarWithdrawQsrBloc>.value(
          value: _pillarWithdrawQsrBloc,
        ),
      ],
      child: Builder(builder: _buildBody),
    );
  }

  Widget _buildBody(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final String? selectedAddress = _lastAddress ?? kSelectedAddress;

    return MultiBlocListener(
      listeners: <SingleChildWidget>[
        BlocListener<PillarsByOwnerBloc, FetchState<List<PillarInfo>>>(
          listener: (BuildContext context, FetchState<List<PillarInfo>> state) {
            final String? pending = _pendingRegisteredPillarName;
            if (pending != null &&
                state is FetchPopulated<List<PillarInfo>> &&
                state.data.any((PillarInfo p) => p.name == pending)) {
              _expandedPillarNameNotifier.value = pending;
              if (_showMyPillarPanel) {
                _ensurePillarQsrInfoLoaded();
              }
              setState(() {
                _pendingRegisteredPillarName = null;
              });
            }
          },
        ),
        BlocListener<DelegationBloc, DelegationState>(
          listener: (BuildContext context, DelegationState state) {
            if (state is DelegationDone) {
              _delegatingPillarNameNotifier.value = null;
              context.read<DelegationStatsBloc>().add(
                FetchRequestData(address: Address.parse(kSelectedAddress!)),
              );
            } else if (state is DelegationFailure) {
              _delegatingPillarNameNotifier.value = null;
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
              _collectingNotifier.value = false;
              final Address addr = Address.parse(kSelectedAddress!);
              _uncollectedPillarBloc.add(FetchRequestData(address: addr));
              _uncollectedSentinelBloc?.add(FetchRequestData(address: addr));
            } else if (state.status == SendTransactionStatus.failure) {
              _collectingNotifier.value = false;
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
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (_activeSubTab == NodesSubTab.pillars)
            _PillarTopBar(
              selectedAddress: selectedAddress,
              showMyPillarPanel: _showMyPillarPanel,
              pendingRegisteredPillarName: _pendingRegisteredPillarName,
              expandedPillarNameListenable: _expandedPillarNameNotifier,
              collectingListenable: _collectingNotifier,
              uncollectedPillarBloc: _uncollectedPillarBloc,
              onOpenMyPillar: () {
                _ensurePillarQsrInfoLoaded();
                setState(() {
                  _pendingRegisteredPillarName = null;
                  _showMyPillarPanel = true;
                });
              },
              onCloseMyPillar: () => setState(() {
                _showMyPillarPanel = false;
                _pendingRegisteredPillarName = null;
              }),
              onRefreshPendingPillar: () => _refreshPendingPillar(context),
              onOpenSpawnPillar: () => unawaited(_openSpawnPillar(context)),
              onFocusSearch: _searchFocusNode.requestFocus,
              onUndelegate: (String name) =>
                  unawaited(_confirmAndUndelegate(context, name)),
              onCollectPillarRewards: () => _collectPillarRewards(context),
              onRetryPillarRewards: () => _retryPillarRewards(context),
              onShowRewardsModal: () =>
                  unawaited(_showRewardsModal(context, isSentinel: false)),
            )
          else
            _SentinelTopBar(
              sentinelsByOwnerBloc: _sentinelsByOwnerBloc!,
              uncollectedSentinelBloc: _uncollectedSentinelBloc!,
              sentinelWithdrawQsrBloc: _sentinelWithdrawQsrBloc!,
              collectingListenable: _collectingNotifier,
              onCollectSentinelRewards: () => _collectSentinelRewards(context),
              onRetrySentinelRewards: () => _retrySentinelRewards(context),
              onShowRewardsModal: () =>
                  unawaited(_showRewardsModal(context, isSentinel: true)),
              onDepositQsr: () =>
                  unawaited(_showQsrDepositDialog(context, isSentinel: true)),
              onWithdrawQsr: () {
                final String? addr = kSelectedAddress;
                if (addr != null) {
                  _sentinelWithdrawQsrBloc!.add(
                    SentinelWithdrawQsrRequested(address: Address.parse(addr)),
                  );
                }
              },
              onDisassemble: () =>
                  unawaited(_confirmAndRevokeSentinel(context)),
            ),
          if (_activeSubTab == NodesSubTab.pillars)
            Selector<AppUiPreferencesNotifier, bool>(
              selector: (_, AppUiPreferencesNotifier p) =>
                  p.pillarMode != FeatureDisplayMode.off,
              builder: (_, bool pillarModeAllowsPanel, _) {
                return AnimatedSize(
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
                            child: _OwnedPillarSection(
                              pendingRegisteredPillarName:
                                  _pendingRegisteredPillarName,
                              expandedPillarNameListenable:
                                  _expandedPillarNameNotifier,
                              copiedKeyListenable: _copiedKeyNotifier,
                              pillarQsrInfoBloc: _pillarQsrInfoBloc,
                              pillarDepositQsrBloc: _pillarDepositQsrBloc,
                              pillarWithdrawQsrBloc: _pillarWithdrawQsrBloc,
                              onEnsureQsrInfoLoaded: _ensurePillarQsrInfoLoaded,
                              onRefreshPendingPillar: () =>
                                  _refreshPendingPillar(context),
                              onCopyAddress: _copyWithFeedback,
                              onUpdatePillar: (PillarInfo p) =>
                                  unawaited(_openUpdatePillar(context, p)),
                              onDepositQsr: () => unawaited(
                                _showQsrDepositDialog(
                                  context,
                                  isSentinel: false,
                                ),
                              ),
                              onWithdrawQsr: () => _pillarWithdrawQsrBloc.add(
                                PillarWithdrawQsrRequested(
                                  address: Address.parse(kSelectedAddress!),
                                ),
                              ),
                              onRevoked: () {
                                setState(() => _showMyPillarPanel = false);
                                _pillarsBloc.add(
                                  const InfiniteListRefreshRequested(),
                                );
                              },
                            ),
                          )
                        : const SizedBox.shrink(
                            key: ValueKey<String>('my_pillar_panel_closed'),
                          ),
                  ),
                );
              },
            ),
          const SizedBox(height: 12),
          Expanded(child: _buildTableCard(context, tokens, selectedAddress)),
        ],
      ),
    );
  }

  Widget _buildTableCard(
    BuildContext context,
    SyriusThemeTokens tokens,
    String? selectedAddress,
  ) {
    return SyriusCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 14, 0),
            child: Row(
              children: <Widget>[
                BlocSelector<PillarsBloc, InfiniteListState<PillarInfo>, int>(
                  bloc: _pillarsBloc,
                  selector: (InfiniteListState<PillarInfo> state) =>
                      _pillarsBloc.totalCount ?? state.data?.length ?? 0,
                  builder: (BuildContext context, int pillarsCount) {
                    return _UnderlineTabButton(
                      label: context.l10n.pillars,
                      count: pillarsCount,
                      active: _activeSubTab == NodesSubTab.pillars,
                      onTap: () => _switchSubTab(NodesSubTab.pillars),
                    );
                  },
                ),
                const SizedBox(width: 20),
                if (_sentinelsBloc != null)
                  BlocSelector<
                    SentinelsBloc,
                    InfiniteListState<SentinelInfo>,
                    int
                  >(
                    bloc: _sentinelsBloc,
                    selector: (InfiniteListState<SentinelInfo> state) =>
                        _sentinelsBloc!.totalCount ?? state.data?.length ?? 0,
                    builder: (BuildContext context, int sentinelsCount) {
                      return _UnderlineTabButton(
                        label: context.l10n.sentinels,
                        count: sentinelsCount,
                        active: _activeSubTab == NodesSubTab.sentinels,
                        onTap: () => _switchSubTab(NodesSubTab.sentinels),
                      );
                    },
                  )
                else
                  _UnderlineTabButton(
                    label: context.l10n.sentinels,
                    active: _activeSubTab == NodesSubTab.sentinels,
                    onTap: () => _switchSubTab(NodesSubTab.sentinels),
                  ),
                const Spacer(),
                if (_activeSubTab == NodesSubTab.pillars) ...<Widget>[
                  SizedBox(
                    width: 200,
                    height: 34,
                    child: ValueListenableBuilder<bool>(
                      valueListenable: _hasSearchTextNotifier,
                      builder: (BuildContext context, bool hasText, _) {
                        return TextField(
                          controller: _searchController,
                          focusNode: _searchFocusNode,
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
                            suffixIcon: hasText
                                ? IconButton(
                                    padding: EdgeInsets.zero,
                                    iconSize: 14,
                                    onPressed: _searchController.clear,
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
                  _PillarSortMenu(
                    sortFieldListenable: _sortFieldNotifier,
                    onSelected: (_PillarSortField selected) {
                      _sortFieldNotifier.value = selected;
                    },
                  ),
                ] else
                  _SentinelSpawnButton(
                    sentinelsByOwnerBloc: _sentinelsByOwnerBloc!,
                    onPressed: () => unawaited(_openSpawnSentinel(context)),
                  ),
              ],
            ),
          ),
          const SyriusDivider(),
          Expanded(
            child: _activeSubTab == NodesSubTab.pillars
                ? _PillarsListSection(
                    pillarsBloc: _pillarsBloc,
                    selectedAddress: selectedAddress,
                    searchQueryListenable: _searchQueryNotifier,
                    sortFieldListenable: _sortFieldNotifier,
                    expandedPillarNameListenable: _expandedPillarNameNotifier,
                    delegatingPillarNameListenable:
                        _delegatingPillarNameNotifier,
                    copiedKeyListenable: _copiedKeyNotifier,
                    onToggleExpand: _toggleExpandPillar,
                    onDelegate: _delegateToPillar,
                    onCopyAddress: _copyWithFeedback,
                  )
                : _SentinelsListSection(
                    sentinelsBloc: _sentinelsBloc!,
                    selectedAddress: selectedAddress,
                  ),
          ),
        ],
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
      _revokeSentinelBloc?.add(const RevokeSentinelRequested());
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
                                _formatRawAmount(
                                  availableQsr,
                                  kQsrCoin.decimals,
                                ),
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
        _sentinelDepositQsrBloc?.add(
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
    _collectingNotifier.value = true;
    _sendTransactionBloc.add(
      SendTransactionInitiateFromBlock(
        block: zenon!.embedded.pillar.collectReward(),
        fromAddress: kSelectedAddress!,
        reasonForGeneratingPlasma: context.l10n.collectPillarRewards,
      ),
    );
  }

  void _collectSentinelRewards(BuildContext context) {
    _collectingNotifier.value = true;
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
      _expandedPillarNameNotifier.value = registeredPillarName;
      _searchController.clear();
      setState(() {
        _activeSubTab = NodesSubTab.pillars;
        _showMyPillarPanel = true;
        _pendingRegisteredPillarName = registeredPillarName;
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
      _sentinelsBloc?.add(const InfiniteListRefreshRequested());
      final String? selected = kSelectedAddress;
      if (selected != null) {
        _sentinelsByOwnerBloc?.add(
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
    _uncollectedSentinelBloc?.add(
      FetchRequestData(address: Address.parse(address)),
    );
  }
}

class _OptionalFiatBuilder extends StatelessWidget {
  const _OptionalFiatBuilder({required this.enabled, required this.builder});

  final bool enabled;
  final Widget Function(BuildContext context, FiatPriceService? fiatService)
  builder;

  @override
  Widget build(BuildContext context) {
    if (!enabled) {
      return builder(context, null);
    }
    FiatPriceService? fiatService;
    try {
      fiatService = context.watch<FiatPriceService>();
    } on ProviderNotFoundException {
      fiatService = null;
    }
    return builder(context, fiatService);
  }
}

class _PillarTopBar extends StatelessWidget {
  const _PillarTopBar({
    required this.selectedAddress,
    required this.showMyPillarPanel,
    required this.pendingRegisteredPillarName,
    required this.expandedPillarNameListenable,
    required this.collectingListenable,
    required this.uncollectedPillarBloc,
    required this.onOpenMyPillar,
    required this.onCloseMyPillar,
    required this.onRefreshPendingPillar,
    required this.onOpenSpawnPillar,
    required this.onFocusSearch,
    required this.onUndelegate,
    required this.onCollectPillarRewards,
    required this.onRetryPillarRewards,
    required this.onShowRewardsModal,
  });

  final String? selectedAddress;
  final bool showMyPillarPanel;
  final String? pendingRegisteredPillarName;
  final ValueListenable<String?> expandedPillarNameListenable;
  final ValueListenable<bool> collectingListenable;
  final UncollectedPillarRewardsBloc uncollectedPillarBloc;
  final VoidCallback onOpenMyPillar;
  final VoidCallback onCloseMyPillar;
  final VoidCallback onRefreshPendingPillar;
  final VoidCallback onOpenSpawnPillar;
  final VoidCallback onFocusSearch;
  final ValueChanged<String> onUndelegate;
  final VoidCallback onCollectPillarRewards;
  final VoidCallback onRetryPillarRewards;
  final VoidCallback onShowRewardsModal;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return Selector<AppUiPreferencesNotifier, FeatureDisplayMode>(
      selector: (_, AppUiPreferencesNotifier p) => p.pillarMode,
      builder: (BuildContext context, FeatureDisplayMode pillarMode, _) {
        final bool allowPillarOperator = pillarMode != FeatureDisplayMode.off;
        return BlocBuilder<PillarsByOwnerBloc, FetchState<List<PillarInfo>>>(
          builder:
              (BuildContext context, FetchState<List<PillarInfo>> ownedState) {
                final bool hasMultipleOwned =
                    ownedState is FetchPopulated<List<PillarInfo>> &&
                    ownedState.data.length > 1;
                if (hasMultipleOwned) {
                  return ValueListenableBuilder<String?>(
                    valueListenable: expandedPillarNameListenable,
                    builder:
                        (BuildContext context, String? expandedPillarName, _) {
                          return _buildForOwnedState(
                            context,
                            tokens,
                            pillarMode: pillarMode,
                            allowPillarOperator: allowPillarOperator,
                            ownedState: ownedState,
                            ownedPillar: _resolveOwnedPillar(
                              ownedState,
                              pendingRegisteredPillarName:
                                  pendingRegisteredPillarName,
                              expandedPillarName: expandedPillarName,
                            ),
                          );
                        },
                  );
                }
                return _buildForOwnedState(
                  context,
                  tokens,
                  pillarMode: pillarMode,
                  allowPillarOperator: allowPillarOperator,
                  ownedState: ownedState,
                  ownedPillar: _resolveOwnedPillar(
                    ownedState,
                    pendingRegisteredPillarName: pendingRegisteredPillarName,
                    expandedPillarName: expandedPillarNameListenable.value,
                  ),
                );
              },
        );
      },
    );
  }

  Widget _buildForOwnedState(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required FeatureDisplayMode pillarMode,
    required bool allowPillarOperator,
    required FetchState<List<PillarInfo>> ownedState,
    required PillarInfo? ownedPillar,
  }) {
    if (allowPillarOperator &&
        showMyPillarPanel &&
        ownedPillar == null &&
        pendingRegisteredPillarName != null) {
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
                  assetPath: 'assets/lottie/ic_anim_pillar.lottie',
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
                          pendingRegisteredPillarName!,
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
                  onPressed: isLoadingOwner ? null : onRefreshPendingPillar,
                ),
                const SizedBox(width: 8),
                SyriusPillButton(
                  label: context.l10n.close,
                  icon: Icons.close_rounded,
                  height: 36,
                  onPressed: onCloseMyPillar,
                ),
              ],
            ),
          );
        },
      );
    }

    if (allowPillarOperator && showMyPillarPanel && ownedPillar != null) {
      final bool isProducing = _isPillarProducing(ownedPillar);
      return SyriusCard(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        child: Row(
          children: <Widget>[
            const SyriusHoverLottie(
              assetPath: 'assets/lottie/ic_anim_pillar.lottie',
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
            _UncollectedRewardsControls(
              rewardBloc: uncollectedPillarBloc,
              collectingListenable: collectingListenable,
              includeQsr: false,
              onCollect: onCollectPillarRewards,
              onRetry: onRetryPillarRewards,
            ),
            const Spacer(),
            SyriusPillButton(
              label: context.l10n.close,
              icon: Icons.close_rounded,
              height: 36,
              onPressed: onCloseMyPillar,
            ),
          ],
        ),
      );
    }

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
              onTap: ownedPillar != null ? onOpenMyPillar : onOpenSpawnPillar,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    const SyriusHoverLottie(
                      assetPath: 'assets/lottie/ic_anim_pillar.lottie',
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
                onPressed: onOpenSpawnPillar,
              ),
            ],
            const SizedBox(width: 24),
          ] else ...<Widget>[
            _DelegatedToSummary(
              selectedAddress: selectedAddress,
              onFocusSearch: onFocusSearch,
              onUndelegate: onUndelegate,
            ),
            const SizedBox(width: 28),
          ],
          _UncollectedRewardsControls(
            rewardBloc: uncollectedPillarBloc,
            collectingListenable: collectingListenable,
            includeQsr: false,
            onCollect: onCollectPillarRewards,
            onRetry: onRetryPillarRewards,
          ),
          const Spacer(),
          if (leadWithOwnedPillar)
            BlocSelector<
              DelegationStatsBloc,
              FetchState<DelegationInfo>,
              String?
            >(
              selector: (FetchState<DelegationInfo> delState) =>
                  delState is FetchPopulated<DelegationInfo>
                  ? delState.data.name
                  : null,
              builder: (BuildContext context, String? delName) {
                if (delName == null) {
                  return const SizedBox.shrink();
                }
                return Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: _ChangeDelegationButton(
                    delegatedPillarName: delName,
                    onFocusSearch: onFocusSearch,
                    onUndelegate: onUndelegate,
                  ),
                );
              },
            ),
          SyriusGhostButton(
            label: context.l10n.rewards,
            icon: Icons.bar_chart_rounded,
            onPressed: onShowRewardsModal,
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
                  onOpenSpawnPillar();
                } else if (value == 'mine' && ownedPillar != null) {
                  onOpenMyPillar();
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
}

class _DelegatedToSummary extends StatelessWidget {
  const _DelegatedToSummary({
    required this.selectedAddress,
    required this.onFocusSearch,
    required this.onUndelegate,
  });

  final String? selectedAddress;
  final VoidCallback onFocusSearch;
  final ValueChanged<String> onUndelegate;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return BlocSelector<
      DelegationStatsBloc,
      FetchState<DelegationInfo>,
      String?
    >(
      selector: (FetchState<DelegationInfo> delState) =>
          delState is FetchPopulated<DelegationInfo>
          ? delState.data.name
          : null,
      builder: (BuildContext context, String? delName) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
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
                      delName ?? context.l10n.noneYet,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: delName != null
                            ? tokens.textPrimary
                            : tokens.textMuted,
                      ),
                    ),
                    if (delName != null)
                      _DelegatedWeightLabel(selectedAddress: selectedAddress),
                  ],
                ),
              ],
            ),
            if (delName != null) ...<Widget>[
              const SizedBox(width: 14),
              _ChangeDelegationButton(
                delegatedPillarName: delName,
                onFocusSearch: onFocusSearch,
                onUndelegate: onUndelegate,
              ),
            ],
          ],
        );
      },
    );
  }
}

class _DelegatedWeightLabel extends StatelessWidget {
  const _DelegatedWeightLabel({required this.selectedAddress});

  final String? selectedAddress;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return BlocSelector<MultipleBalanceBloc, MultipleBalanceState, BigInt>(
      selector: (MultipleBalanceState balState) =>
          balState.data?[selectedAddress ?? kSelectedAddress]?.znn() ??
          BigInt.zero,
      builder: (BuildContext context, BigInt weightZnn) {
        return Selector<
          AppUiPreferencesNotifier,
          ({bool hideBalances, bool showFiatValues})
        >(
          selector: (_, AppUiPreferencesNotifier p) =>
              (hideBalances: p.hideBalances, showFiatValues: p.showFiatValues),
          builder:
              (
                BuildContext context,
                ({bool hideBalances, bool showFiatValues}) prefs,
                _,
              ) {
                final String formattedWeightZnn = prefs.hideBalances
                    ? '••••'
                    : _formatRawAmount(weightZnn, kZnnCoin.decimals);
                return Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    const SizedBox(width: 8),
                    Text(
                      '· $formattedWeightZnn ${kZnnCoin.symbol} '
                      '${context.l10n.weight.toLowerCase()}',
                      style: tokens.monoStyle(
                        fontSize: 12.5,
                        color: tokens.textSecondary,
                      ),
                    ),
                    if (prefs.showFiatValues && weightZnn > BigInt.zero)
                      _OptionalFiatBuilder(
                        enabled: true,
                        builder:
                            (
                              BuildContext context,
                              FiatPriceService? fiatService,
                            ) {
                              final String? weightUsd = fiatService
                                  ?.formatTokenUsd(
                                    tokenStandard: kZnnCoin.tokenStandard,
                                    rawAmount: weightZnn,
                                    decimals: kZnnCoin.decimals,
                                    approximate: true,
                                    hidden: prefs.hideBalances,
                                  );
                              if (weightUsd == null) {
                                return const SizedBox.shrink();
                              }
                              return Padding(
                                padding: const EdgeInsets.only(left: 6),
                                child: Text(
                                  weightUsd,
                                  style: tokens.monoStyle(
                                    fontSize: 12,
                                    color: tokens.textMuted,
                                  ),
                                ),
                              );
                            },
                      ),
                  ],
                );
              },
        );
      },
    );
  }
}

class _ChangeDelegationButton extends StatelessWidget {
  const _ChangeDelegationButton({
    required this.delegatedPillarName,
    required this.onFocusSearch,
    required this.onUndelegate,
  });

  final String delegatedPillarName;
  final VoidCallback onFocusSearch;
  final ValueChanged<String> onUndelegate;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return PopupMenuButton<String>(
      color: tokens.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: tokens.border),
      ),
      tooltip: context.l10n.change,
      onSelected: (String value) {
        if (value == 'switch') {
          onFocusSearch();
        } else if (value == 'undelegate') {
          onUndelegate(delegatedPillarName);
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
}

class _OwnedPillarSection extends StatelessWidget {
  const _OwnedPillarSection({
    required this.pendingRegisteredPillarName,
    required this.expandedPillarNameListenable,
    required this.copiedKeyListenable,
    required this.pillarQsrInfoBloc,
    required this.pillarDepositQsrBloc,
    required this.pillarWithdrawQsrBloc,
    required this.onEnsureQsrInfoLoaded,
    required this.onRefreshPendingPillar,
    required this.onCopyAddress,
    required this.onUpdatePillar,
    required this.onDepositQsr,
    required this.onWithdrawQsr,
    required this.onRevoked,
  });

  final String? pendingRegisteredPillarName;
  final ValueListenable<String?> expandedPillarNameListenable;
  final ValueListenable<String?> copiedKeyListenable;
  final CreatePillarQsrInfoBloc pillarQsrInfoBloc;
  final PillarDepositQsrBloc pillarDepositQsrBloc;
  final PillarWithdrawQsrBloc pillarWithdrawQsrBloc;
  final VoidCallback onEnsureQsrInfoLoaded;
  final VoidCallback onRefreshPendingPillar;
  final void Function(String copyKey, String text) onCopyAddress;
  final ValueChanged<PillarInfo> onUpdatePillar;
  final VoidCallback onDepositQsr;
  final VoidCallback onWithdrawQsr;
  final VoidCallback onRevoked;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return BlocBuilder<PillarsByOwnerBloc, FetchState<List<PillarInfo>>>(
      builder: (BuildContext context, FetchState<List<PillarInfo>> ownedState) {
        final bool hasMultipleOwned =
            ownedState is FetchPopulated<List<PillarInfo>> &&
            ownedState.data.length > 1;
        if (hasMultipleOwned) {
          return ValueListenableBuilder<String?>(
            valueListenable: expandedPillarNameListenable,
            builder: (BuildContext context, String? expandedPillarName, _) {
              return _buildContent(
                context,
                tokens,
                ownedState: ownedState,
                ownedPillar: _resolveOwnedPillar(
                  ownedState,
                  pendingRegisteredPillarName: pendingRegisteredPillarName,
                  expandedPillarName: expandedPillarName,
                ),
              );
            },
          );
        }
        return _buildContent(
          context,
          tokens,
          ownedState: ownedState,
          ownedPillar: _resolveOwnedPillar(
            ownedState,
            pendingRegisteredPillarName: pendingRegisteredPillarName,
            expandedPillarName: expandedPillarNameListenable.value,
          ),
        );
      },
    );
  }

  Widget _buildContent(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required FetchState<List<PillarInfo>> ownedState,
    required PillarInfo? ownedPillar,
  }) {
    if (ownedPillar == null) {
      if (pendingRegisteredPillarName == null) {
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
                      '${pendingRegisteredPillarName!} · $statusText',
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
                    onPressed: isLoadingOwner ? null : onRefreshPendingPillar,
                  ),
                ],
              ),
            ),
          );
        },
      );
    }

    onEnsureQsrInfoLoaded();
    final PillarInfo p = ownedPillar;
    final int uptime = computeMomentumUptimePercentage(
      p.producedMomentums,
      p.expectedMomentums,
    );
    final String formattedPillarWeight = _kCompactFormat.format(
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
              assetPath: 'assets/lottie/ic_anim_pillar.lottie',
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
                        Selector<
                          AppUiPreferencesNotifier,
                          ({bool hideBalances, bool showFiatValues})
                        >(
                          selector: (_, AppUiPreferencesNotifier prefs) => (
                            hideBalances: prefs.hideBalances,
                            showFiatValues: prefs.showFiatValues,
                          ),
                          builder:
                              (
                                BuildContext context,
                                ({bool hideBalances, bool showFiatValues})
                                prefs,
                                _,
                              ) {
                                if (!prefs.showFiatValues) {
                                  return const SizedBox.shrink();
                                }
                                return _OptionalFiatBuilder(
                                  enabled: true,
                                  builder:
                                      (
                                        BuildContext context,
                                        FiatPriceService? fiatService,
                                      ) {
                                        final String? lockedFiat = fiatService
                                            ?.formatTokenUsd(
                                              tokenStandard:
                                                  kZnnCoin.tokenStandard,
                                              rawAmount:
                                                  pillarRegisterZnnAmount,
                                              decimals: kZnnCoin.decimals,
                                              approximate: true,
                                              hidden: prefs.hideBalances,
                                            );
                                        if (lockedFiat == null) {
                                          return const SizedBox.shrink();
                                        }
                                        return Text(
                                          lockedFiat,
                                          style: tokens.monoStyle(
                                            fontSize: 12,
                                            color: tokens.textMuted,
                                          ),
                                        );
                                      },
                                );
                              },
                        ),
                      ],
                    ),
                  ),
                  SyriusKeyValueRow(
                    label: context.l10n.producer,
                    value: _CopyableAddress(
                      copyKey: 'mine_producer_${p.name}',
                      address: p.producerAddress.toString(),
                      copiedKeyListenable: copiedKeyListenable,
                      onCopy: onCopyAddress,
                    ),
                  ),
                  SyriusKeyValueRow(
                    label: context.l10n.reward,
                    value: _CopyableAddress(
                      copyKey: 'mine_reward_${p.name}',
                      address: p.withdrawAddress.toString(),
                      copiedKeyListenable: copiedKeyListenable,
                      onCopy: onCopyAddress,
                    ),
                  ),
                  SyriusKeyValueRow(
                    label: context.l10n.momentums,
                    value: Text(
                      context.l10n.producedOfExpectedMomentums(
                        _kIntFormat.format(p.producedMomentums),
                        _kIntFormat.format(p.expectedMomentums),
                        '$uptime',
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
                  BlocSelector<
                    CreatePillarQsrInfoBloc,
                    FetchState<CreatePillarQsrInfoData>,
                    CreatePillarQsrInfoData?
                  >(
                    bloc: pillarQsrInfoBloc,
                    selector: (FetchState<CreatePillarQsrInfoData> state) =>
                        state is FetchPopulated<CreatePillarQsrInfoData>
                        ? state.data
                        : null,
                    builder: (BuildContext ctx, CreatePillarQsrInfoData? info) {
                      final String depositedAmt = info != null
                          ? _formatRawAmount(info.deposit, coinDecimals)
                          : '';
                      final String costAmt = info != null
                          ? _formatRawAmount(info.cost, coinDecimals)
                          : '';
                      final String depositedText = info != null
                          ? '$depositedAmt ${kQsrCoin.symbol}'
                          : '—';
                      final String slotCostSuffix = info != null
                          ? ' ${ctx.l10n.ofAmount(costAmt)}'
                          : '';
                      return SyriusKeyValueRow(
                        label: ctx.l10n.depositedText,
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
                      );
                    },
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
                              label: _formatCooldownText(
                                context,
                                p.revokeCooldown,
                              ),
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
                    onPressed: () => onUpdatePillar(p),
                  ),
                  const SizedBox(height: 8),
                  BlocSelector<
                    PillarDepositQsrBloc,
                    PillarDepositQsrState,
                    bool
                  >(
                    bloc: pillarDepositQsrBloc,
                    selector: (PillarDepositQsrState state) =>
                        state is PillarDepositQsrLoading,
                    builder: (BuildContext context, bool depositingQsr) {
                      return SyriusPillButton(
                        label: context.l10n.depositQsr,
                        icon: Icons.arrow_downward_rounded,
                        compact: true,
                        isLoading: depositingQsr,
                        onPressed: depositingQsr ? null : onDepositQsr,
                      );
                    },
                  ),
                  const SizedBox(height: 8),
                  BlocSelector<
                    CreatePillarQsrInfoBloc,
                    FetchState<CreatePillarQsrInfoData>,
                    bool
                  >(
                    bloc: pillarQsrInfoBloc,
                    selector: (FetchState<CreatePillarQsrInfoData> state) =>
                        state is FetchPopulated<CreatePillarQsrInfoData> &&
                        state.data.deposit > BigInt.zero,
                    builder: (BuildContext context, bool hasDeposit) {
                      return BlocSelector<
                        PillarWithdrawQsrBloc,
                        PillarWithdrawQsrState,
                        bool
                      >(
                        bloc: pillarWithdrawQsrBloc,
                        selector: (PillarWithdrawQsrState state) =>
                            state is PillarWithdrawQsrLoading,
                        builder: (BuildContext context, bool withdrawingQsr) {
                          return SyriusPillButton(
                            label: context.l10n.withdrawQsr,
                            icon: Icons.arrow_upward_rounded,
                            compact: true,
                            isLoading: withdrawingQsr,
                            onPressed: !withdrawingQsr && hasDeposit
                                ? onWithdrawQsr
                                : null,
                          );
                        },
                      );
                    },
                  ),
                  const SizedBox(height: 8),
                  RevokePillarButton(
                    pillarName: p.name,
                    enabled: p.isRevocable,
                    disabledTooltip: p.isRevocable
                        ? null
                        : context.l10n.revocableIn(
                            _formatCooldownText(context, p.revokeCooldown),
                          ),
                    onRevoked: onRevoked,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SentinelTopBar extends StatelessWidget {
  const _SentinelTopBar({
    required this.sentinelsByOwnerBloc,
    required this.uncollectedSentinelBloc,
    required this.sentinelWithdrawQsrBloc,
    required this.collectingListenable,
    required this.onCollectSentinelRewards,
    required this.onRetrySentinelRewards,
    required this.onShowRewardsModal,
    required this.onDepositQsr,
    required this.onWithdrawQsr,
    required this.onDisassemble,
  });

  final SentinelsByOwnerBloc sentinelsByOwnerBloc;
  final UncollectedSentinelRewardsBloc uncollectedSentinelBloc;
  final SentinelWithdrawQsrBloc sentinelWithdrawQsrBloc;
  final ValueListenable<bool> collectingListenable;
  final VoidCallback onCollectSentinelRewards;
  final VoidCallback onRetrySentinelRewards;
  final VoidCallback onShowRewardsModal;
  final VoidCallback onDepositQsr;
  final VoidCallback onWithdrawQsr;
  final VoidCallback onDisassemble;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return Selector<AppUiPreferencesNotifier, FeatureDisplayMode>(
      selector: (_, AppUiPreferencesNotifier p) => p.sentinelMode,
      builder: (BuildContext context, FeatureDisplayMode sentinelMode, _) {
        if (sentinelMode == FeatureDisplayMode.off) {
          return const SizedBox.shrink();
        }
        return BlocSelector<
          SentinelsByOwnerBloc,
          FetchState<List<SentinelInfo>>,
          SentinelInfo?
        >(
          bloc: sentinelsByOwnerBloc,
          selector: (FetchState<List<SentinelInfo>> ownedState) =>
              ownedState is FetchPopulated<List<SentinelInfo>> &&
                  ownedState.data.isNotEmpty
              ? ownedState.data.first
              : null,
          builder: (BuildContext context, SentinelInfo? owned) {
            if (sentinelMode == FeatureDisplayMode.auto && owned == null) {
              return const SizedBox.shrink();
            }
            return SyriusCard(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              child: Row(
                children: <Widget>[
                  const SyriusHoverLottie(
                    assetPath: 'assets/lottie/ic_anim_sentinel.lottie',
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
                                ? ZenonAddressUtils.getLabel(
                                    owned.owner.toString(),
                                  )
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
                  _UncollectedRewardsControls(
                    rewardBloc: uncollectedSentinelBloc,
                    collectingListenable: collectingListenable,
                    includeQsr: true,
                    onCollect: onCollectSentinelRewards,
                    onRetry: onRetrySentinelRewards,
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
                              : _formatCooldownText(
                                  context,
                                  owned.revokeCooldown,
                                ),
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
                    onPressed: onShowRewardsModal,
                  ),
                  const SizedBox(width: 4),
                  BlocSelector<
                    SentinelWithdrawQsrBloc,
                    SentinelWithdrawQsrState,
                    bool
                  >(
                    bloc: sentinelWithdrawQsrBloc,
                    selector: (SentinelWithdrawQsrState state) =>
                        state is SentinelWithdrawQsrLoading,
                    builder: (BuildContext context, bool sentinelWithdrawing) {
                      return PopupMenuButton<String>(
                        color: tokens.surface,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                          side: BorderSide(color: tokens.border),
                        ),
                        icon: Icon(
                          Icons.more_horiz,
                          color: tokens.textSecondary,
                        ),
                        onSelected: (String value) {
                          if (value == 'deposit') {
                            onDepositQsr();
                          } else if (value == 'withdraw' &&
                              !sentinelWithdrawing) {
                            onWithdrawQsr();
                          } else if (value == 'disassemble') {
                            onDisassemble();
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
                      );
                    },
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

class _SentinelSpawnButton extends StatelessWidget {
  const _SentinelSpawnButton({
    required this.sentinelsByOwnerBloc,
    required this.onPressed,
  });

  final SentinelsByOwnerBloc sentinelsByOwnerBloc;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Selector<AppUiPreferencesNotifier, bool>(
      selector: (_, AppUiPreferencesNotifier p) =>
          p.sentinelMode != FeatureDisplayMode.off,
      builder: (BuildContext context, bool sentinelModeEnabled, _) {
        if (!sentinelModeEnabled) {
          return const SizedBox.shrink();
        }
        return BlocSelector<
          SentinelsByOwnerBloc,
          FetchState<List<SentinelInfo>>,
          bool
        >(
          bloc: sentinelsByOwnerBloc,
          selector: (FetchState<List<SentinelInfo>> state) =>
              state is FetchPopulated<List<SentinelInfo>> &&
              state.data.isNotEmpty,
          builder: (BuildContext context, bool ownsSentinel) {
            if (ownsSentinel) {
              return const SizedBox.shrink();
            }
            return SyriusPillButton(
              label: context.l10n.spawn,
              icon: Icons.add_rounded,
              compact: true,
              onPressed: onPressed,
            );
          },
        );
      },
    );
  }
}

class _UncollectedRewardsControls extends StatelessWidget {
  const _UncollectedRewardsControls({
    required this.rewardBloc,
    required this.collectingListenable,
    required this.includeQsr,
    required this.onCollect,
    required this.onRetry,
  });

  final BlocBase<FetchState<UncollectedReward>> rewardBloc;
  final ValueListenable<bool> collectingListenable;
  final bool includeQsr;
  final VoidCallback onCollect;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return BlocBuilder<
      BlocBase<FetchState<UncollectedReward>>,
      FetchState<UncollectedReward>
    >(
      bloc: rewardBloc,
      builder:
          (BuildContext context, FetchState<UncollectedReward> rewardState) {
            if (rewardState is FetchFailure<UncollectedReward>) {
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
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
                ],
              );
            }

            final bool isPopulated =
                rewardState is FetchPopulated<UncollectedReward>;
            final BigInt znnAmt = isPopulated
                ? rewardState.data.znnAmount
                : BigInt.zero;
            final BigInt qsrAmt = isPopulated
                ? rewardState.data.qsrAmount
                : BigInt.zero;
            final bool canCollect =
                isPopulated &&
                (znnAmt > BigInt.zero || (includeQsr && qsrAmt > BigInt.zero));

            return Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (!isPopulated)
                  SyriusMetricBlock(
                    label: context.l10n.toCollect,
                    value: '—',
                    valueSuffix: includeQsr ? 'ZNN · QSR' : kZnnCoin.symbol,
                    suffixColor: tokens.textMuted,
                  )
                else
                  Selector<
                    AppUiPreferencesNotifier,
                    ({bool hideBalances, bool showFiatValues})
                  >(
                    selector: (_, AppUiPreferencesNotifier p) => (
                      hideBalances: p.hideBalances,
                      showFiatValues: p.showFiatValues,
                    ),
                    builder:
                        (
                          BuildContext context,
                          ({bool hideBalances, bool showFiatValues}) prefs,
                          _,
                        ) {
                          final bool hasNonZero =
                              znnAmt > BigInt.zero ||
                              (includeQsr && qsrAmt > BigInt.zero);
                          return _OptionalFiatBuilder(
                            enabled: prefs.showFiatValues && hasNonZero,
                            builder:
                                (
                                  BuildContext context,
                                  FiatPriceService? fiatService,
                                ) {
                                  return _buildPopulatedMetric(
                                    context,
                                    tokens,
                                    hideBalances: prefs.hideBalances,
                                    showFiatValues: prefs.showFiatValues,
                                    fiatService: fiatService,
                                    znnAmt: znnAmt,
                                    qsrAmt: qsrAmt,
                                  );
                                },
                          );
                        },
                  ),
                const SizedBox(width: 16),
                ValueListenableBuilder<bool>(
                  valueListenable: collectingListenable,
                  builder: (BuildContext context, bool collecting, _) {
                    return SyriusPillButton(
                      label: context.l10n.collect,
                      isLoading: collecting,
                      onPressed: canCollect ? onCollect : null,
                    );
                  },
                ),
              ],
            );
          },
    );
  }

  Widget _buildPopulatedMetric(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required bool hideBalances,
    required bool showFiatValues,
    required FiatPriceService? fiatService,
    required BigInt znnAmt,
    required BigInt qsrAmt,
  }) {
    if (includeQsr) {
      final String znnStr = hideBalances
          ? '••••'
          : _formatRawAmount(znnAmt, kZnnCoin.decimals);
      final String qsrStr = hideBalances
          ? '••••'
          : _formatRawAmount(qsrAmt, kQsrCoin.decimals);
      final double? dualUsd =
          showFiatValues &&
              fiatService != null &&
              (znnAmt > BigInt.zero || qsrAmt > BigInt.zero)
          ? fiatService.totalDualCoinUsd(znnRaw: znnAmt, qsrRaw: qsrAmt)
          : null;
      final String? dualFiatText =
          showFiatValues &&
              fiatService != null &&
              (znnAmt > BigInt.zero || qsrAmt > BigInt.zero)
          ? (hideBalances
                ? FiatPriceService.formatUsd(0, approximate: true, hidden: true)
                : dualUsd != null
                ? FiatPriceService.formatUsd(dualUsd, approximate: true)
                : null)
          : null;
      return Column(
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
    }

    final String? znnFiat =
        showFiatValues && fiatService != null && znnAmt > BigInt.zero
        ? fiatService.formatTokenUsd(
            tokenStandard: kZnnCoin.tokenStandard,
            rawAmount: znnAmt,
            decimals: kZnnCoin.decimals,
            approximate: true,
            hidden: hideBalances,
          )
        : null;
    return SyriusMetricBlock(
      label: context.l10n.toCollect,
      value: hideBalances
          ? '••••'
          : _formatRawAmount(znnAmt, kZnnCoin.decimals),
      valueSuffix: kZnnCoin.symbol,
      suffixColor: tokens.znnInk,
      secondaryText: znnFiat,
      dimValue: znnAmt == BigInt.zero && !hideBalances,
    );
  }
}

class _PillarSortMenu extends StatelessWidget {
  const _PillarSortMenu({
    required this.sortFieldListenable,
    required this.onSelected,
  });

  final ValueListenable<_PillarSortField> sortFieldListenable;
  final ValueChanged<_PillarSortField> onSelected;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    String labelFor(_PillarSortField field) => switch (field) {
      _PillarSortField.weight => context.l10n.weight,
      _PillarSortField.apr => context.l10n.aprEst,
      _PillarSortField.uptime => context.l10n.uptime,
      _PillarSortField.name => context.l10n.name,
    };

    return ValueListenableBuilder<_PillarSortField>(
      valueListenable: sortFieldListenable,
      builder: (BuildContext context, _PillarSortField sortField, _) {
        return PopupMenuButton<_PillarSortField>(
          color: tokens.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(color: tokens.border),
          ),
          onSelected: onSelected,
          itemBuilder: (_) => _PillarSortField.values.map((_PillarSortField f) {
            final bool active = f == sortField;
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
              label: labelFor(sortField),
              icon: Icons.swap_vert_rounded,
              compact: true,
              onPressed: () {},
            ),
          ),
        );
      },
    );
  }
}

class _PreparedPillarEntry {
  const _PreparedPillarEntry({
    required this.pillar,
    required this.ownerAddress,
    required this.producerAddress,
    required this.withdrawAddress,
    required this.lowerName,
    required this.lowerProducer,
    required this.uptimeRatio,
    required this.uptimePercent,
    required this.uptimeLabel,
    required this.weightLabel,
    required this.sharesLabel,
    required this.apr,
    required this.aprLabel,
    required this.aprMuted,
  });

  final PillarInfo pillar;
  final String ownerAddress;
  final String producerAddress;
  final String withdrawAddress;
  final String lowerName;
  final String lowerProducer;
  final double uptimeRatio;
  final int uptimePercent;
  final String uptimeLabel;
  final String weightLabel;
  final String sharesLabel;
  final double? apr;
  final String aprLabel;
  final bool aprMuted;
}

class _PillarsListSection extends StatelessWidget {
  const _PillarsListSection({
    required this.pillarsBloc,
    required this.selectedAddress,
    required this.searchQueryListenable,
    required this.sortFieldListenable,
    required this.expandedPillarNameListenable,
    required this.delegatingPillarNameListenable,
    required this.copiedKeyListenable,
    required this.onToggleExpand,
    required this.onDelegate,
    required this.onCopyAddress,
  });

  final PillarsBloc pillarsBloc;
  final String? selectedAddress;
  final ValueListenable<String> searchQueryListenable;
  final ValueListenable<_PillarSortField> sortFieldListenable;
  final ValueListenable<String?> expandedPillarNameListenable;
  final ValueListenable<String?> delegatingPillarNameListenable;
  final ValueListenable<String?> copiedKeyListenable;
  final ValueChanged<String> onToggleExpand;
  final ValueChanged<String> onDelegate;
  final void Function(String copyKey, String text) onCopyAddress;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<PillarsBloc, InfiniteListState<PillarInfo>>(
      bloc: pillarsBloc,
      builder: (BuildContext context, InfiniteListState<PillarInfo> state) {
        final List<PillarInfo> loaded = state.data ?? const <PillarInfo>[];
        return switch (state.status) {
          InfiniteListStatus.initial => const SyriusLoadingWidget(),
          InfiniteListStatus.failure when loaded.isEmpty => SyriusErrorWidget(
            state.error!,
          ),
          InfiniteListStatus.failure || InfiniteListStatus.success =>
            BlocSelector<
              DelegationStatsBloc,
              FetchState<DelegationInfo>,
              String?
            >(
              selector: (FetchState<DelegationInfo> delState) =>
                  delState is FetchPopulated<DelegationInfo>
                  ? delState.data.name
                  : null,
              builder: (BuildContext context, String? delegatedName) {
                return BlocSelector<
                  MultipleBalanceBloc,
                  MultipleBalanceState,
                  bool
                >(
                  selector: (MultipleBalanceState balState) {
                    final BigInt znnBal =
                        balState.data?[selectedAddress ?? kSelectedAddress]
                            ?.znn() ??
                        BigInt.zero;
                    return znnBal >= kMinDelegationAmount;
                  },
                  builder: (BuildContext context, bool canDelegate) {
                    return _PillarsTableView(
                      pillarsBloc: pillarsBloc,
                      pillars: loaded,
                      hasReachedMax: state.hasReachedMax,
                      hasLoadMoreError:
                          state.status == InfiniteListStatus.failure,
                      selectedAddress: selectedAddress,
                      delegatedName: delegatedName,
                      canDelegate: canDelegate,
                      searchQueryListenable: searchQueryListenable,
                      sortFieldListenable: sortFieldListenable,
                      expandedPillarNameListenable:
                          expandedPillarNameListenable,
                      delegatingPillarNameListenable:
                          delegatingPillarNameListenable,
                      copiedKeyListenable: copiedKeyListenable,
                      onToggleExpand: onToggleExpand,
                      onDelegate: onDelegate,
                      onCopyAddress: onCopyAddress,
                    );
                  },
                );
              },
            ),
        };
      },
    );
  }
}

class _PillarsTableView extends StatefulWidget {
  const _PillarsTableView({
    required this.pillarsBloc,
    required this.pillars,
    required this.hasReachedMax,
    required this.hasLoadMoreError,
    required this.selectedAddress,
    required this.delegatedName,
    required this.canDelegate,
    required this.searchQueryListenable,
    required this.sortFieldListenable,
    required this.expandedPillarNameListenable,
    required this.delegatingPillarNameListenable,
    required this.copiedKeyListenable,
    required this.onToggleExpand,
    required this.onDelegate,
    required this.onCopyAddress,
  });

  final PillarsBloc pillarsBloc;
  final List<PillarInfo> pillars;
  final bool hasReachedMax;
  final bool hasLoadMoreError;
  final String? selectedAddress;
  final String? delegatedName;
  final bool canDelegate;
  final ValueListenable<String> searchQueryListenable;
  final ValueListenable<_PillarSortField> sortFieldListenable;
  final ValueListenable<String?> expandedPillarNameListenable;
  final ValueListenable<String?> delegatingPillarNameListenable;
  final ValueListenable<String?> copiedKeyListenable;
  final ValueChanged<String> onToggleExpand;
  final ValueChanged<String> onDelegate;
  final void Function(String copyKey, String text) onCopyAddress;

  @override
  State<_PillarsTableView> createState() => _PillarsTableViewState();
}

class _PillarsTableViewState extends State<_PillarsTableView> {
  List<PillarInfo>? _cachedSourcePillars;
  int _cachedSourceLength = -1;
  bool? _cachedHasCompleteTotals;
  List<_PreparedPillarEntry> _preparedEntries = const <_PreparedPillarEntry>[];
  final Map<_PillarSortField, List<_PreparedPillarEntry>> _sortedByFieldCache =
      <_PillarSortField, List<_PreparedPillarEntry>>{};
  List<_PreparedPillarEntry> _visibleEntries = const <_PreparedPillarEntry>[];

  @override
  void initState() {
    super.initState();
    widget.searchQueryListenable.addListener(_onFilterOrSortChanged);
    widget.sortFieldListenable.addListener(_onFilterOrSortChanged);
    _recomputeMemoizedEntries();
  }

  @override
  void didUpdateWidget(covariant _PillarsTableView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.searchQueryListenable != widget.searchQueryListenable) {
      oldWidget.searchQueryListenable.removeListener(_onFilterOrSortChanged);
      widget.searchQueryListenable.addListener(_onFilterOrSortChanged);
    }
    if (oldWidget.sortFieldListenable != widget.sortFieldListenable) {
      oldWidget.sortFieldListenable.removeListener(_onFilterOrSortChanged);
      widget.sortFieldListenable.addListener(_onFilterOrSortChanged);
    }
    _recomputeMemoizedEntries();
  }

  @override
  void dispose() {
    widget.searchQueryListenable.removeListener(_onFilterOrSortChanged);
    widget.sortFieldListenable.removeListener(_onFilterOrSortChanged);
    super.dispose();
  }

  bool _computeHasCompleteNetworkTotals() {
    final int? totalCount = widget.pillarsBloc.totalCount;
    return totalCount != null && totalCount > 0
        ? widget.pillars.length >= totalCount
        : widget.hasReachedMax;
  }

  void _ensurePreparedEntries(bool hasCompleteNetworkTotals) {
    if (identical(_cachedSourcePillars, widget.pillars) &&
        _cachedSourceLength == widget.pillars.length &&
        _cachedHasCompleteTotals == hasCompleteNetworkTotals) {
      return;
    }

    BigInt totalWeight = BigInt.zero;
    int totalProducedMomentums = 0;
    if (hasCompleteNetworkTotals) {
      for (final PillarInfo p in widget.pillars) {
        totalWeight += p.weight;
        totalProducedMomentums += p.producedMomentums;
      }
    }

    _preparedEntries = List<_PreparedPillarEntry>.generate(
      widget.pillars.length,
      (int i) {
        final PillarInfo p = widget.pillars[i];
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
        return _PreparedPillarEntry(
          pillar: p,
          ownerAddress: p.ownerAddress.toString(),
          producerAddress: producerAddress,
          withdrawAddress: p.withdrawAddress.toString(),
          lowerName: p.name.toLowerCase(),
          lowerProducer: producerAddress.toLowerCase(),
          uptimeRatio: uptimeRatio,
          uptimePercent: uptimePercent,
          uptimeLabel: '$uptimePercent%',
          weightLabel: '${_kCompactFormat.format(weightVal)} ZNN',
          sharesLabel:
              '${p.giveMomentumRewardPercentage}% / '
              '${p.giveDelegateRewardPercentage}%',
          apr: apr,
          aprLabel: aprLabel,
          aprMuted: apr == null || apr <= 0.05,
        );
      },
      growable: false,
    );
    _cachedSourcePillars = widget.pillars;
    _cachedSourceLength = widget.pillars.length;
    _cachedHasCompleteTotals = hasCompleteNetworkTotals;
    _sortedByFieldCache.clear();
  }

  List<_PreparedPillarEntry> _getSortedEntries(
    _PillarSortField sortField,
    bool hasCompleteNetworkTotals,
  ) {
    final List<_PreparedPillarEntry>? cached = _sortedByFieldCache[sortField];
    if (cached != null) {
      return cached;
    }
    final List<_PreparedPillarEntry> sorted = List<_PreparedPillarEntry>.of(
      _preparedEntries,
    );
    switch (sortField) {
      case _PillarSortField.weight:
        sorted.sort(
          (_PreparedPillarEntry a, _PreparedPillarEntry b) =>
              b.pillar.weight.compareTo(a.pillar.weight),
        );
      case _PillarSortField.apr:
        if (hasCompleteNetworkTotals) {
          sorted.sort(
            (_PreparedPillarEntry a, _PreparedPillarEntry b) =>
                (b.apr ?? 0).compareTo(a.apr ?? 0),
          );
        }
      case _PillarSortField.uptime:
        sorted.sort(
          (_PreparedPillarEntry a, _PreparedPillarEntry b) =>
              b.uptimeRatio.compareTo(a.uptimeRatio),
        );
      case _PillarSortField.name:
        sorted.sort(
          (_PreparedPillarEntry a, _PreparedPillarEntry b) =>
              a.lowerName.compareTo(b.lowerName),
        );
    }
    _sortedByFieldCache[sortField] = sorted;
    return sorted;
  }

  bool _recomputeMemoizedEntries() {
    final bool hasCompleteNetworkTotals = _computeHasCompleteNetworkTotals();
    _ensurePreparedEntries(hasCompleteNetworkTotals);

    final _PillarSortField sortField = widget.sortFieldListenable.value;
    final List<_PreparedPillarEntry> sorted = _getSortedEntries(
      sortField,
      hasCompleteNetworkTotals,
    );

    final String query = widget.searchQueryListenable.value;
    final List<_PreparedPillarEntry> nextVisible;
    if (query.isEmpty) {
      nextVisible = sorted;
    } else {
      nextVisible = <_PreparedPillarEntry>[
        for (final _PreparedPillarEntry entry in sorted)
          if (entry.lowerName.contains(query) ||
              entry.lowerProducer.contains(query))
            entry,
      ];
    }

    if (_sameEntryOrder(_visibleEntries, nextVisible)) {
      return false;
    }
    _visibleEntries = nextVisible;
    return true;
  }

  static bool _sameEntryOrder(
    List<_PreparedPillarEntry> a,
    List<_PreparedPillarEntry> b,
  ) {
    if (identical(a, b)) {
      return true;
    }
    if (a.length != b.length) {
      return false;
    }
    for (int i = 0; i < a.length; i++) {
      if (!identical(a[i], b[i])) {
        return false;
      }
    }
    return true;
  }

  void _onFilterOrSortChanged() {
    if (!mounted) {
      return;
    }
    if (_recomputeMemoizedEntries()) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final List<_PreparedPillarEntry> filtered = _visibleEntries;
    if (filtered.isEmpty && widget.hasReachedMax) {
      return SyriusEmptyState(message: context.l10n.noneYet);
    }

    final String? activeAddress = widget.selectedAddress ?? kSelectedAddress;

    return Column(
      children: <Widget>[
        const _PillarsTableHeader(),
        const SyriusDivider(),
        Expanded(
          child: SyriusPaginatedListView(
            itemCount: filtered.length,
            hasReachedMax: widget.hasReachedMax,
            hasLoadMoreError: widget.hasLoadMoreError,
            isLoadingMore: widget.pillarsBloc.isLoadingMoreListenable,
            dataIdentity: widget.pillars,
            separatorBuilder: (_, _) => const SyriusDivider(),
            onLoadMore: () =>
                widget.pillarsBloc.add(const InfiniteListMoreRequested()),
            itemBuilder: (BuildContext context, int index) {
              final _PreparedPillarEntry entry = filtered[index];
              return _PillarRow(
                entry: entry,
                isMine: entry.ownerAddress == activeAddress,
                isDelegated: widget.delegatedName == entry.pillar.name,
                canDelegate: widget.canDelegate,
                expandedPillarNameListenable:
                    widget.expandedPillarNameListenable,
                delegatingPillarNameListenable:
                    widget.delegatingPillarNameListenable,
                copiedKeyListenable: widget.copiedKeyListenable,
                onToggleExpand: widget.onToggleExpand,
                onDelegate: widget.onDelegate,
                onCopyAddress: widget.onCopyAddress,
              );
            },
          ),
        ),
      ],
    );
  }
}

class _PillarsTableHeader extends StatelessWidget {
  const _PillarsTableHeader();

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return Padding(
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
    );
  }
}

class _PillarRow extends StatefulWidget {
  const _PillarRow({
    required this.entry,
    required this.isMine,
    required this.isDelegated,
    required this.canDelegate,
    required this.expandedPillarNameListenable,
    required this.delegatingPillarNameListenable,
    required this.copiedKeyListenable,
    required this.onToggleExpand,
    required this.onDelegate,
    required this.onCopyAddress,
  });

  final _PreparedPillarEntry entry;
  final bool isMine;
  final bool isDelegated;
  final bool canDelegate;
  final ValueListenable<String?> expandedPillarNameListenable;
  final ValueListenable<String?> delegatingPillarNameListenable;
  final ValueListenable<String?> copiedKeyListenable;
  final ValueChanged<String> onToggleExpand;
  final ValueChanged<String> onDelegate;
  final void Function(String copyKey, String text) onCopyAddress;

  @override
  State<_PillarRow> createState() => _PillarRowState();
}

class _PillarRowState extends State<_PillarRow> {
  late bool _isExpanded;
  late bool _hasExpanded;
  late bool _isDelegating;
  Widget? _cachedActionButton;

  @override
  void initState() {
    super.initState();
    _isExpanded =
        widget.expandedPillarNameListenable.value == widget.entry.pillar.name;
    _hasExpanded = _isExpanded;
    _isDelegating =
        widget.delegatingPillarNameListenable.value == widget.entry.pillar.name;
    widget.expandedPillarNameListenable.addListener(_onExpandedChanged);
    widget.delegatingPillarNameListenable.addListener(_onDelegatingChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _cachedActionButton = null;
  }

  @override
  void didUpdateWidget(covariant _PillarRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.expandedPillarNameListenable !=
        widget.expandedPillarNameListenable) {
      oldWidget.expandedPillarNameListenable.removeListener(_onExpandedChanged);
      widget.expandedPillarNameListenable.addListener(_onExpandedChanged);
    }
    if (oldWidget.delegatingPillarNameListenable !=
        widget.delegatingPillarNameListenable) {
      oldWidget.delegatingPillarNameListenable.removeListener(
        _onDelegatingChanged,
      );
      widget.delegatingPillarNameListenable.addListener(_onDelegatingChanged);
    }
    final bool prevDelegating = _isDelegating;
    if (oldWidget.entry.pillar.name != widget.entry.pillar.name) {
      _isExpanded =
          widget.expandedPillarNameListenable.value == widget.entry.pillar.name;
      if (_isExpanded) {
        _hasExpanded = true;
      }
      _isDelegating =
          widget.delegatingPillarNameListenable.value ==
          widget.entry.pillar.name;
    }
    if (oldWidget.isDelegated != widget.isDelegated ||
        oldWidget.canDelegate != widget.canDelegate ||
        prevDelegating != _isDelegating) {
      _cachedActionButton = null;
    }
  }

  @override
  void dispose() {
    widget.expandedPillarNameListenable.removeListener(_onExpandedChanged);
    widget.delegatingPillarNameListenable.removeListener(_onDelegatingChanged);
    super.dispose();
  }

  void _handleToggleExpand() => widget.onToggleExpand(widget.entry.pillar.name);

  void _handleDelegate() => widget.onDelegate(widget.entry.pillar.name);

  void _onExpandedChanged() {
    final bool next =
        widget.expandedPillarNameListenable.value == widget.entry.pillar.name;
    if (next != _isExpanded && mounted) {
      setState(() {
        _isExpanded = next;
        if (next) {
          _hasExpanded = true;
        }
      });
    }
  }

  void _onDelegatingChanged() {
    final bool next =
        widget.delegatingPillarNameListenable.value == widget.entry.pillar.name;
    if (next != _isDelegating && mounted) {
      setState(() {
        _isDelegating = next;
        _cachedActionButton = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final _PreparedPillarEntry entry = widget.entry;
    final PillarInfo p = entry.pillar;
    final TextStyle monoStyle = tokens.monoStyle();
    final Widget actionButton = _cachedActionButton ??= SizedBox(
      width: 112,
      child: Align(
        alignment: Alignment.centerRight,
        child: widget.isDelegated
            ? SyriusPillButton(
                label: context.l10n.delegated,
                compact: true,
                onPressed: null,
              )
            : SyriusPillButton(
                label: context.l10n.delegateKey.capitalize(),
                compact: true,
                isLoading: _isDelegating,
                onPressed: widget.canDelegate ? _handleDelegate : null,
              ),
      ),
    );

    final Widget headerRow = InkWell(
      onTap: _handleToggleExpand,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        child: Row(
          children: <Widget>[
            Expanded(
              flex: 3,
              child: Row(
                children: <Widget>[
                  Icon(
                    _isExpanded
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
                  if (widget.isMine) ...<Widget>[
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
                entry.weightLabel,
                textAlign: TextAlign.right,
                style: monoStyle,
              ),
            ),
            Expanded(
              flex: 2,
              child: Text(
                entry.sharesLabel,
                textAlign: TextAlign.right,
                style: tokens.monoStyle(color: tokens.textSecondary),
              ),
            ),
            Expanded(
              flex: 2,
              child: Text(
                entry.uptimeLabel,
                textAlign: TextAlign.right,
                style: monoStyle,
              ),
            ),
            Expanded(
              flex: 2,
              child: Text(
                entry.aprLabel,
                textAlign: TextAlign.right,
                style: entry.aprMuted
                    ? tokens.monoStyle(color: tokens.textMuted)
                    : monoStyle,
              ),
            ),
            actionButton,
          ],
        ),
      ),
    );

    if (!_hasExpanded) {
      return headerRow;
    }

    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      color: _isExpanded ? tokens.surfaceElevated : Colors.transparent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          headerRow,
          AnimatedSize(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: _isExpanded
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(42, 2, 24, 12),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Column(
                            children: <Widget>[
                              SyriusKeyValueRow(
                                label: context.l10n.producer,
                                value: _CopyableAddress(
                                  copyKey: 'row_producer_${p.name}',
                                  address: entry.producerAddress,
                                  copiedKeyListenable:
                                      widget.copiedKeyListenable,
                                  onCopy: widget.onCopyAddress,
                                ),
                              ),
                              SyriusKeyValueRow(
                                label: context.l10n.reward,
                                value: _CopyableAddress(
                                  copyKey: 'row_reward_${p.name}',
                                  address: entry.withdrawAddress,
                                  copiedKeyListenable:
                                      widget.copiedKeyListenable,
                                  onCopy: widget.onCopyAddress,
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
                                  context.l10n.producedOfExpectedMomentums(
                                    _kIntFormat.format(p.producedMomentums),
                                    _kIntFormat.format(p.expectedMomentums),
                                    '${entry.uptimePercent}',
                                  ),
                                  style: tokens.monoStyle(fontSize: 12.5),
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
                                      onTap: () {
                                        final String explorer = context
                                            .read<AppUiPreferencesNotifier>()
                                            .selectedExplorer;
                                        unawaited(
                                          NavigationUtils.openUrl(
                                            '$explorer/pillar/${entry.ownerAddress}',
                                          ),
                                        );
                                      },
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: <Widget>[
                                          Icon(
                                            Icons.open_in_new_rounded,
                                            size: 13,
                                            color: tokens.textMuted,
                                          ),
                                          const SizedBox(width: 5),
                                          Text(
                                            context.l10n.explorer.toLowerCase(),
                                            style: TextStyle(
                                              fontSize: 12.5,
                                              color: tokens.textSecondary,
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
  }
}

class _CopyableAddress extends StatelessWidget {
  const _CopyableAddress({
    required this.copyKey,
    required this.address,
    required this.copiedKeyListenable,
    required this.onCopy,
  });

  final String copyKey;
  final String address;
  final ValueListenable<String?> copiedKeyListenable;
  final void Function(String copyKey, String text) onCopy;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return Row(
      children: <Widget>[
        Text(
          _shortenAddress(address),
          style: tokens.monoStyle(fontSize: 12.5, color: tokens.textSecondary),
        ),
        const SizedBox(width: 6),
        ValueListenableBuilder<String?>(
          valueListenable: copiedKeyListenable,
          builder: (BuildContext context, String? activeCopiedKey, _) {
            final bool copied = activeCopiedKey == copyKey;
            return Tooltip(
              message: copied ? context.l10n.copiedToClipboard : address,
              child: InkWell(
                borderRadius: BorderRadius.circular(4),
                onTap: () => onCopy(copyKey, address),
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: Icon(
                    copied ? Icons.check_rounded : Icons.copy_rounded,
                    size: 13,
                    color: copied ? tokens.znnGreen : tokens.textMuted,
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

class _SentinelsListSection extends StatelessWidget {
  const _SentinelsListSection({
    required this.sentinelsBloc,
    required this.selectedAddress,
  });

  final SentinelsBloc sentinelsBloc;
  final String? selectedAddress;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return BlocBuilder<SentinelsBloc, InfiniteListState<SentinelInfo>>(
      bloc: sentinelsBloc,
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

    final String? activeAddress = selectedAddress ?? kSelectedAddress;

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
            isLoadingMore: sentinelsBloc.isLoadingMoreListenable,
            dataIdentity: sentinels,
            separatorBuilder: (_, _) => const SyriusDivider(),
            onLoadMore: () =>
                sentinelsBloc.add(const InfiniteListMoreRequested()),
            itemBuilder: (BuildContext context, int index) {
              final SentinelInfo s = sentinels[index];
              final String ownerStr = s.owner.toString();
              final bool isMine = ownerStr == activeAddress;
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
                                  ? ZenonAddressUtils.getLabel(ownerStr)
                                  : _shortenAddress(ownerStr),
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
                        _formatAgeText(context, s.registrationTimestamp),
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
                            : _formatCooldownText(context, s.revokeCooldown),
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
    required this.active,
    required this.onTap,
    this.count,
  });

  final String label;
  final int? count;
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
                if (count != null) ...<Widget>[
                  const SizedBox(width: 7),
                  Text(
                    '$count',
                    style: tokens.monoStyle(
                      fontSize: 12,
                      color: tokens.textMuted,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
