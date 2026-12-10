import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import 'package:lottie/lottie.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/model/model.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Tab content rendering the redesigned Home overview (Screens 01–06).
class DashboardTabChild extends StatefulWidget {
  /// Creates a [DashboardTabChild].
  const DashboardTabChild({super.key, this.changePage});

  /// Optional callback used by dashboard actions to switch active [Tabs].
  final void Function(Tabs)? changePage;

  @override
  State<DashboardTabChild> createState() => _DashboardTabChildState();
}

class _DashboardTabChildState extends State<DashboardTabChild>
    with TickerProviderStateMixin {
  static final NumberFormat _amountFormat = NumberFormat('#,##0.####');
  static const String _kAllAddressesOption = '__all_addresses__';

  bool _allAddressesFilter = false;
  bool _tokensExpanded = false;
  bool _pendingExpanded = false;
  bool _hadInFlightTx = false;
  bool _collectingAll = false;
  bool _copiedAddress = false;
  Timer? _copiedResetTimer;
  Timer? _risingResetTimer;
  String? _lastRewardsAddress;

  // Fiat polling attachment (gated strictly on uiPrefs.showFiatValues)
  AppUiPreferencesNotifier? _uiPrefsNotifier;
  FiatPriceService? _fiatService;
  bool _fiatPollingAcquired = false;

  // Value-flash state on ZNN/QSR balance changes (Screen 02 #home-open).
  String? _lastBalanceAddress;
  BigInt? _lastZnnRaw;
  BigInt? _lastQsrRaw;
  late final AnimationController _znnFlashController;
  late final AnimationController _qsrFlashController;

  // Activity row rise & unseen zap arrival tracking (Screens 02 & 06).
  bool _activityInitialized = false;
  final Set<String> _knownActivityHashes = <String>{};
  final Set<String> _risingActivityHashes = <String>{};
  final Set<String> _sessionCelebratedZapHashes = <String>{};
  final Set<String> _seedingZapAddresses = <String>{};
  final Map<String, int> _sessionZapBaselineHeight = <String, int>{};
  final Map<String, int> _sessionZapBaselineTimestampMs = <String, int>{};
  static const int _kZapPairingWindowMs = 2 * 60 * 1000;
  static const int _kMaxRetainedUnmatchedZapLegs = 64;
  static final Expando<List<_RecentUnmatchedZapLeg>> _unmatchedZapLegsByPrefs =
      Expando<List<_RecentUnmatchedZapLeg>>('unmatchedZapLegs');

  bool _zapModalOpen = false;
  bool _zapModalPending = false;
  _LiveZapModalState? _activeZapModal;
  String? _deferredZapSelectedAddress;
  List<AccountBlock>? _deferredZapBlocks;

  @override
  void initState() {
    super.initState();
    _znnFlashController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );
    _qsrFlashController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );
    if (kPerfTraceEnabled) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) {
          return;
        }
        PerfTrace.milestone('dashboard_first_frame');
        PerfTrace.maybeExitAfter('dashboard_first_frame');
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final AppUiPreferencesNotifier? uiPrefs =
        _tryReadProvider<AppUiPreferencesNotifier>(context);
    if (!identical(uiPrefs, _uiPrefsNotifier)) {
      _uiPrefsNotifier?.removeListener(_syncFiatPolling);
      _uiPrefsNotifier = uiPrefs;
      _uiPrefsNotifier?.addListener(_syncFiatPolling);
    }

    final FiatPriceService? fiat = _tryReadProvider<FiatPriceService>(context);
    if (!identical(fiat, _fiatService)) {
      _releaseFiatPolling();
      _fiatService = fiat;
    }
    _syncFiatPolling();
  }

  void _syncFiatPolling() {
    final bool shouldPoll =
        _fiatService != null && (_uiPrefsNotifier?.showFiatValues ?? false);
    if (shouldPoll && !_fiatPollingAcquired) {
      _fiatService!.acquirePolling();
      _fiatPollingAcquired = true;
    } else if (!shouldPoll && _fiatPollingAcquired) {
      _releaseFiatPolling();
    }
  }

  void _releaseFiatPolling() {
    if (_fiatPollingAcquired) {
      _fiatService?.releasePolling();
      _fiatPollingAcquired = false;
    }
  }

  @override
  void dispose() {
    _copiedResetTimer?.cancel();
    _risingResetTimer?.cancel();
    _activeZapModal = null;
    _deferredZapSelectedAddress = null;
    _deferredZapBlocks = null;
    _uiPrefsNotifier?.removeListener(_syncFiatPolling);
    _releaseFiatPolling();
    _znnFlashController.dispose();
    _qsrFlashController.dispose();
    super.dispose();
  }

  T? _tryReadProvider<T>(BuildContext context, {bool listen = false}) {
    try {
      return Provider.of<T>(context, listen: listen);
    } on Object {
      return null;
    }
  }

  bool _isAllAddressesFilter(BuildContext context) {
    final ShellNavigationController? nav =
        _tryReadProvider<ShellNavigationController>(context);
    return nav?.dashboardAllAddressesFilter.value ?? _allAddressesFilter;
  }

  void _setAllAddressesFilter(BuildContext context, bool value) {
    final ShellNavigationController? nav =
        _tryReadProvider<ShellNavigationController>(context);
    if (nav != null) {
      nav.dashboardAllAddressesFilter.value = value;
    }
    setState(() {
      _allAddressesFilter = value;
    });
  }

  Address? _activityQueryAddress([BuildContext? context]) {
    final bool allAddresses = context != null
        ? _isAllAddressesFilter(context)
        : _allAddressesFilter;
    if (allAddresses) {
      return null;
    }
    final String? addr = kSelectedAddress;
    if (addr == null || addr.isEmpty) {
      return null;
    }
    return Address.parse(addr);
  }

  void _maybeFlashBalances({
    required String address,
    required BigInt znnRaw,
    required BigInt qsrRaw,
  }) {
    if (_lastBalanceAddress != address) {
      _lastBalanceAddress = address;
      _lastZnnRaw = znnRaw;
      _lastQsrRaw = qsrRaw;
      return;
    }
    if (_lastZnnRaw != null && _lastZnnRaw != znnRaw) {
      _lastZnnRaw = znnRaw;
      _znnFlashController.forward(from: 0);
    }
    if (_lastQsrRaw != null && _lastQsrRaw != qsrRaw) {
      _lastQsrRaw = qsrRaw;
      _qsrFlashController.forward(from: 0);
    }
  }

  void _handleActivitySnapshot(
    BuildContext context,
    AppUiPreferencesNotifier uiPrefs,
    List<AccountBlock> blocks,
  ) {
    if (blocks.isNotEmpty) {
      final List<String> hashes = blocks
          .map((AccountBlock b) => b.hash.toString())
          .toList();
      if (_activityInitialized) {
        final List<String> newlyArrived = <String>[
          for (final String h in hashes)
            if (!_knownActivityHashes.contains(h)) h,
        ];
        if (newlyArrived.isNotEmpty) {
          _risingActivityHashes.addAll(newlyArrived);
          _risingResetTimer?.cancel();
          _risingResetTimer = Timer(const Duration(milliseconds: 1400), () {
            if (mounted) {
              setState(_risingActivityHashes.clear);
            }
          });
        }
      } else {
        _activityInitialized = true;
      }
      _knownActivityHashes.addAll(hashes);
    } else {
      _activityInitialized = true;
    }

    _checkForUnseenZapArrival(context, uiPrefs, blocks);
  }

  static int _effectiveBlockTimestampMs(AccountBlock block, AccountBlock info) {
    final int ownTs = block.confirmationTimestampMs;
    if (ownTs > 0) {
      return ownTs;
    }
    return info.confirmationTimestampMs;
  }

  static int _zapPairTimestampMs(AccountBlock block, AccountBlock info) {
    final int sendTs = info.confirmationTimestampMs;
    if (sendTs > 0) {
      return sendTs;
    }
    return block.confirmationTimestampMs;
  }

  static bool _isWithinZapPairingWindow(
    int tsA,
    int tsB, {
    required int nowMs,
  }) {
    if (tsA > 0 && tsB > 0) {
      return (tsA - tsB).abs() <= _kZapPairingWindowMs;
    }
    if (tsA == 0 && tsB == 0) {
      return true;
    }
    final int confirmedTs = tsA > 0 ? tsA : tsB;
    return (nowMs - confirmedTs).abs() <= _kZapPairingWindowMs;
  }

  static bool _canPairZapMessages(
    String currentMessage,
    ZapDecodeResult candidate,
  ) {
    return currentMessage.isEmpty ||
        !candidate.hasMessage ||
        candidate.message == currentMessage;
  }

  static int _zapTokenSortOrder(TokenStandard tokenStandard) {
    if (tokenStandard == kZnnCoin.tokenStandard) {
      return 0;
    }
    if (tokenStandard == kQsrCoin.tokenStandard) {
      return 1;
    }
    return 2;
  }

  static String _formatZapAmountDisplay(List<AccountBlock> infos) {
    final List<AccountBlock> nonZero =
        infos.where((AccountBlock info) => info.amount > BigInt.zero).toList()
          ..sort(
            (AccountBlock a, AccountBlock b) => _zapTokenSortOrder(
              a.tokenStandard,
            ).compareTo(_zapTokenSortOrder(b.tokenStandard)),
          );
    if (nonZero.isEmpty) {
      return '0 ZNN';
    }
    return nonZero
        .map((AccountBlock info) {
          final bool isQsr = info.tokenStandard == kQsrCoin.tokenStandard;
          final String symbol =
              info.token?.symbol ??
              (isQsr ? kQsrCoin.symbol : kZnnCoin.symbol);
          final int decimals =
              info.token?.decimals ??
              (isQsr ? kQsrCoin.decimals : kZnnCoin.decimals);
          return '${_formatRawAmount(info.amount, decimals)} $symbol';
        })
        .join(' + ');
  }

  bool _isZapBlockSeen(
    AppUiPreferencesNotifier uiPrefs,
    String selected,
    AccountBlock block,
    AccountBlock info,
  ) {
    final String hashStr = block.hash.toString();
    final int blockTsMs = _effectiveBlockTimestampMs(block, info);
    return _sessionCelebratedZapHashes.contains(hashStr) ||
        uiPrefs.hasSeenZapHash(selected, hashStr) ||
        _isAtOrBelowZapWatermark(
          uiPrefs,
          selected,
          blockHeight: block.height,
          timestampMs: blockTsMs,
        );
  }

  List<_RecentUnmatchedZapLeg> _unmatchedZapLegsFor(
    AppUiPreferencesNotifier uiPrefs, {
    required int nowMs,
  }) {
    final List<_RecentUnmatchedZapLeg> legs =
        (_unmatchedZapLegsByPrefs[uiPrefs] ??= <_RecentUnmatchedZapLeg>[])
          ..removeWhere(
            (_RecentUnmatchedZapLeg leg) =>
                (nowMs - leg.displayedAtMs).abs() > _kZapPairingWindowMs * 2,
          );
    if (legs.length > _kMaxRetainedUnmatchedZapLegs) {
      legs.removeRange(0, legs.length - _kMaxRetainedUnmatchedZapLegs);
    }
    return legs;
  }

  void _recordDisplayedUnmatchedZapLeg(
    AppUiPreferencesNotifier uiPrefs,
    _LiveZapModalState liveState,
  ) {
    if (!liveState.attachedToDialog ||
        liveState.pairedInfos.length != 1 ||
        liveState.blockHashes.length != 1) {
      return;
    }
    final int nowMs = DateTime.now().millisecondsSinceEpoch;
    final List<_RecentUnmatchedZapLeg> legs = _unmatchedZapLegsFor(
      uiPrefs,
      nowMs: nowMs,
    );
    final String hashStr = liveState.blockHashes.first;
    if (legs.any(
      (_RecentUnmatchedZapLeg leg) =>
          leg.selectedAddress == liveState.selectedAddress &&
          leg.blockHash == hashStr,
    )) {
      return;
    }
    legs.add(
      _RecentUnmatchedZapLeg(
        selectedAddress: liveState.selectedAddress,
        blockHash: hashStr,
        senderAddress: liveState.senderAddress,
        tokenStandard: liveState.pairedInfos.first.tokenStandard,
        referenceTsMs: liveState.referenceTsMs,
        displayedAtMs: nowMs,
      ),
    );
  }

  void _refreshReferenceTimestampsFromSnapshot(
    List<AccountBlock> blocks,
    String selected, {
    AppUiPreferencesNotifier? uiPrefs,
    _LiveZapModalState? liveState,
    int? nowMs,
  }) {
    final bool needsLiveTs =
        liveState != null &&
        liveState.selectedAddress == selected &&
        liveState.referenceTsMs == 0;
    final List<_RecentUnmatchedZapLeg>? unmatchedLegs = uiPrefs != null
        ? _unmatchedZapLegsFor(
            uiPrefs,
            nowMs: nowMs ?? DateTime.now().millisecondsSinceEpoch,
          )
        : null;
    final bool needsUnmatchedTs =
        unmatchedLegs != null &&
        unmatchedLegs.any(
          (_RecentUnmatchedZapLeg leg) =>
              leg.selectedAddress == selected && leg.referenceTsMs == 0,
        );
    if (!needsLiveTs && !needsUnmatchedTs) {
      return;
    }
    for (final AccountBlock block in blocks) {
      if (!BlockUtils.isReceiveBlock(block.blockType)) {
        continue;
      }
      final AccountBlock info = block.pairedAccountBlock ?? block;
      if (info.toAddress.toString() != selected) {
        continue;
      }
      final int tsMs = _zapPairTimestampMs(block, info);
      if (tsMs <= 0) {
        continue;
      }
      final String hashStr = block.hash.toString();
      if (needsLiveTs &&
          liveState.referenceTsMs == 0 &&
          liveState.blockHashes.contains(hashStr)) {
        liveState.referenceTsMs = tsMs;
      }
      if (needsUnmatchedTs) {
        for (final _RecentUnmatchedZapLeg leg in unmatchedLegs) {
          if (leg.selectedAddress == selected &&
              leg.referenceTsMs == 0 &&
              leg.blockHash == hashStr) {
            leg.referenceTsMs = tsMs;
          }
        }
      }
    }
  }

  bool _consumeMatchingUnmatchedZapLeg(
    AppUiPreferencesNotifier uiPrefs,
    String selected,
    List<AccountBlock> blocks,
    AccountBlock candidateBlock,
    AccountBlock candidateInfo, {
    required int nowMs,
  }) {
    _refreshReferenceTimestampsFromSnapshot(
      blocks,
      selected,
      uiPrefs: uiPrefs,
      nowMs: nowMs,
    );
    final List<_RecentUnmatchedZapLeg> legs = _unmatchedZapLegsFor(
      uiPrefs,
      nowMs: nowMs,
    );
    if (legs.isEmpty) {
      return false;
    }
    final String senderAddress = candidateInfo.address.toString();
    final int candidateTsMs = _zapPairTimestampMs(
      candidateBlock,
      candidateInfo,
    );
    for (int i = legs.length - 1; i >= 0; i -= 1) {
      final _RecentUnmatchedZapLeg leg = legs[i];
      if (leg.selectedAddress != selected ||
          leg.senderAddress != senderAddress ||
          leg.tokenStandard == candidateInfo.tokenStandard) {
        continue;
      }
      if (_isWithinZapPairingWindow(
        candidateTsMs,
        leg.referenceTsMs,
        nowMs: nowMs,
      )) {
        legs.removeAt(i);
        return true;
      }
    }
    return false;
  }

  bool _hasUnseenWaitingPairInSnapshot(
    AppUiPreferencesNotifier uiPrefs,
    String selected,
    List<AccountBlock> blocks,
    AccountBlock candidateBlock,
    AccountBlock candidateInfo,
    ZapDecodeResult candidateDecoded, {
    required int nowMs,
  }) {
    final String candidateHash = candidateBlock.hash.toString();
    final String senderAddress = candidateInfo.address.toString();
    final int candidateTsMs = _zapPairTimestampMs(
      candidateBlock,
      candidateInfo,
    );
    for (final AccountBlock other in blocks) {
      final String otherHash = other.hash.toString();
      if (otherHash == candidateHash ||
          !BlockUtils.isReceiveBlock(other.blockType)) {
        continue;
      }
      final AccountBlock otherInfo = other.pairedAccountBlock ?? other;
      if (otherInfo.toAddress.toString() != selected ||
          otherInfo.address.toString() != senderAddress) {
        continue;
      }
      if (_isZapBlockSeen(uiPrefs, selected, other, otherInfo)) {
        continue;
      }
      if (otherInfo.tokenStandard == candidateInfo.tokenStandard) {
        continue;
      }
      final int otherTsMs = _zapPairTimestampMs(other, otherInfo);
      if (!_isWithinZapPairingWindow(
        candidateTsMs,
        otherTsMs,
        nowMs: nowMs,
      )) {
        continue;
      }
      final ZapDecodeResult? otherDecoded = ZapMessageCodec.decode(
        otherInfo.data,
        allowLegacyUtf8: false,
      );
      if (otherDecoded == null || !otherDecoded.hasMagicPrefix) {
        continue;
      }
      if (_canPairZapMessages(candidateDecoded.message, otherDecoded)) {
        return true;
      }
    }
    return false;
  }

  void _absorbPairedBlocksIntoLiveState(
    AppUiPreferencesNotifier uiPrefs,
    String selected,
    List<AccountBlock> blocks,
    _LiveZapModalState liveState,
  ) {
    if (liveState.selectedAddress != selected || liveState.isDisposed) {
      return;
    }
    final int nowMs = DateTime.now().millisecondsSinceEpoch;
    // Update the open modal's pairing reference timestamp if its own leg just
    // confirmed before evaluating any companion blocks.
    _refreshReferenceTimestampsFromSnapshot(
      blocks,
      selected,
      liveState: liveState,
      nowMs: nowMs,
    );
    final List<String> absorbedHashes = <String>[];
    for (final AccountBlock block in blocks) {
      if (!BlockUtils.isReceiveBlock(block.blockType)) {
        continue;
      }
      final AccountBlock info = block.pairedAccountBlock ?? block;
      if (info.toAddress.toString() != selected ||
          info.address.toString() != liveState.senderAddress) {
        continue;
      }
      if (_isZapBlockSeen(uiPrefs, selected, block, info)) {
        continue;
      }
      if (liveState.tokenStandards.contains(info.tokenStandard)) {
        continue;
      }
      final int candidateTsMs = _zapPairTimestampMs(block, info);
      if (!_isWithinZapPairingWindow(
        liveState.referenceTsMs,
        candidateTsMs,
        nowMs: nowMs,
      )) {
        continue;
      }
      final ZapDecodeResult? decoded = ZapMessageCodec.decode(
        info.data,
        allowLegacyUtf8: false,
      );
      if (decoded == null || !decoded.hasMagicPrefix) {
        continue;
      }
      if (!_canPairZapMessages(liveState.latestMessage, decoded)) {
        continue;
      }
      // Prefer keeping a complete unseen pair in the waiting snapshot together
      // instead of pulling one of its legs into the currently open modal.
      if (_hasUnseenWaitingPairInSnapshot(
        uiPrefs,
        selected,
        blocks,
        block,
        info,
        decoded,
        nowMs: nowMs,
      )) {
        continue;
      }
      final String hashStr = block.hash.toString();
      _sessionCelebratedZapHashes.add(hashStr);
      absorbedHashes.add(hashStr);
      liveState.blockHashes.add(hashStr);
      liveState.pairedInfos.add(info);
      liveState.tokenStandards.add(info.tokenStandard);
      if (liveState.referenceTsMs == 0 && candidateTsMs > 0) {
        liveState.referenceTsMs = candidateTsMs;
      }
      if (liveState.latestMessage.isEmpty && decoded.hasMessage) {
        liveState.latestMessage = decoded.message;
      }
    }
    if (absorbedHashes.isEmpty) {
      return;
    }
    final String nextAmountDisplay = _formatZapAmountDisplay(
      liveState.pairedInfos,
    );
    final String nextMessage = liveState.latestMessage;
    unawaited(uiPrefs.markZapHashesSeen(selected, absorbedHashes));
    liveState.updateDisplay(amount: nextAmountDisplay, message: nextMessage);
  }

  bool _isAtOrBelowZapWatermark(
    AppUiPreferencesNotifier uiPrefs,
    String address, {
    required int blockHeight,
    required int timestampMs,
  }) {
    if (uiPrefs.isAtOrBelowZapBaseline(
      address,
      blockHeight: blockHeight,
      timestampMs: timestampMs,
    )) {
      return true;
    }
    final int? sessionHeight = _sessionZapBaselineHeight[address];
    if (sessionHeight != null) {
      if (sessionHeight > 0 && blockHeight > 0) {
        return blockHeight <= sessionHeight;
      }
      final int sessionTs = _sessionZapBaselineTimestampMs[address] ?? 0;
      if (sessionTs > 0 && timestampMs > 0) {
        return timestampMs <= sessionTs;
      }
    }
    return false;
  }

  static String? _knownZapSenderLabel(
    AppUiPreferencesNotifier? uiPrefs,
    String senderAddress,
  ) {
    final String? contact = uiPrefs?.contactLabelFor(senderAddress);
    if (contact != null && contact.trim().isNotEmpty) {
      return contact;
    }
    if (kDefaultAddressList.contains(senderAddress)) {
      return kAddressLabelMap[senderAddress] ??
          ZenonAddressUtils.getLabel(senderAddress);
    }
    return null;
  }

  void _deferZapBlocks(String selected, List<AccountBlock> blocks) {
    if (_deferredZapSelectedAddress != selected || _deferredZapBlocks == null) {
      _deferredZapSelectedAddress = selected;
      _deferredZapBlocks = List<AccountBlock>.of(blocks);
      return;
    }
    final List<AccountBlock> merged = List<AccountBlock>.of(blocks);
    final Set<String> seenHashes = <String>{
      for (final AccountBlock b in merged) b.hash.toString(),
    };
    for (final AccountBlock existing in _deferredZapBlocks!) {
      if (seenHashes.add(existing.hash.toString())) {
        merged.add(existing);
      }
    }
    _deferredZapBlocks = merged;
  }

  Future<void> _completeZapBaselineSeed(
    BuildContext context,
    AppUiPreferencesNotifier uiPrefs, {
    required String selected,
    required List<String> baselineHashes,
    required int baselineHeight,
    required int baselineTimestampMs,
  }) async {
    try {
      await uiPrefs.seedSeenZapHashes(
        selected,
        baselineHashes,
        baselineHeight: baselineHeight,
        baselineTimestampMs: baselineTimestampMs,
      );
    } finally {
      _seedingZapAddresses.remove(selected);
    }
    if (!mounted ||
        !context.mounted ||
        _zapModalOpen ||
        _zapModalPending ||
        kSelectedAddress != selected ||
        _deferredZapSelectedAddress != selected ||
        _deferredZapBlocks == null) {
      return;
    }
    final List<AccountBlock> deferredBlocks = _deferredZapBlocks!;
    _deferredZapSelectedAddress = null;
    _deferredZapBlocks = null;
    final AppUiPreferencesNotifier? currentPrefs =
        _tryReadProvider<AppUiPreferencesNotifier>(context);
    if (currentPrefs != null &&
        currentPrefs.hasInitializedSeenZapsFor(selected)) {
      _checkForUnseenZapArrival(context, currentPrefs, deferredBlocks);
    }
  }

  void _checkForUnseenZapArrival(
    BuildContext context,
    AppUiPreferencesNotifier uiPrefs,
    List<AccountBlock> blocks,
  ) {
    final String? selected = kSelectedAddress;
    if (selected == null || selected.isEmpty) {
      return;
    }
    final int nowMs = DateTime.now().millisecondsSinceEpoch;
    // Refresh unconfirmed reference timestamps on every snapshot before seen
    // blocks are skipped so a later confirmation is recorded even if the block
    // leaves the activity page before a subsequent zap arrives.
    _refreshReferenceTimestampsFromSnapshot(
      blocks,
      selected,
      uiPrefs: uiPrefs,
      liveState: _activeZapModal,
      nowMs: nowMs,
    );
    if (_zapModalOpen) {
      _deferZapBlocks(selected, blocks);
      final _LiveZapModalState? activeModal = _activeZapModal;
      if (activeModal != null &&
          activeModal.selectedAddress == selected &&
          !activeModal.absorptionScheduled) {
        activeModal.absorptionScheduled = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          activeModal.absorptionScheduled = false;
          if (!mounted ||
              !identical(_activeZapModal, activeModal) ||
              activeModal.isDisposed) {
            return;
          }
          final List<AccountBlock>? pending =
              _deferredZapSelectedAddress == selected
              ? _deferredZapBlocks
              : null;
          _absorbPairedBlocksIntoLiveState(
            uiPrefs,
            selected,
            pending ?? blocks,
            activeModal,
          );
        });
        SchedulerBinding.instance.ensureVisualUpdate();
      }
      return;
    }
    if (_zapModalPending || _seedingZapAddresses.contains(selected)) {
      _deferZapBlocks(selected, blocks);
      return;
    }

    // Seed historical zap hashes AND a per-address block-height / timestamp
    // baseline watermark silently on the first baseline load so freshly
    // imported wallets and older paginated history (page 2+) never celebrate
    // historical zaps.
    if (!uiPrefs.hasInitializedSeenZapsFor(selected)) {
      final bool isAllFilter = _isAllAddressesFilter(context);
      bool sawSelectedBlock = false;
      int maxHeight = 0;
      int maxTimestampMs = 0;
      final List<String> baselineHashes = <String>[];

      for (final AccountBlock block in blocks) {
        final bool isReceive = BlockUtils.isReceiveBlock(block.blockType);
        final AccountBlock info = block.pairedAccountBlock ?? block;
        final bool belongsToSelected =
            block.address.toString() == selected ||
            (isReceive && info.toAddress.toString() == selected);
        if (!belongsToSelected) {
          continue;
        }
        sawSelectedBlock = true;
        if (block.height > maxHeight) {
          maxHeight = block.height;
        }
        final int tsMs = _effectiveBlockTimestampMs(block, info);
        if (tsMs > maxTimestampMs) {
          maxTimestampMs = tsMs;
        }
        if (isReceive && info.toAddress.toString() == selected) {
          final ZapDecodeResult? decoded = ZapMessageCodec.decode(
            info.data,
            allowLegacyUtf8: false,
          );
          if (decoded != null && decoded.hasMagicPrefix) {
            baselineHashes.add(block.hash.toString());
          }
        }
      }

      // When viewing All Addresses, avoid locking in an empty 0 watermark for
      // `selected` if none of the loaded blocks belong to `selected` yet.
      if (isAllFilter && !sawSelectedBlock) {
        return;
      }

      if (_seedingZapAddresses.add(selected)) {
        _sessionCelebratedZapHashes.addAll(baselineHashes);
        _sessionZapBaselineHeight[selected] = maxHeight;
        _sessionZapBaselineTimestampMs[selected] = maxTimestampMs;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          unawaited(
            _completeZapBaselineSeed(
              context,
              uiPrefs,
              selected: selected,
              baselineHashes: baselineHashes,
              baselineHeight: maxHeight,
              baselineTimestampMs: maxTimestampMs,
            ),
          );
        });
        SchedulerBinding.instance.ensureVisualUpdate();
      }
      return;
    }

    String? senderAddress;
    int primaryTsMs = 0;
    List<String> groupHashes = const <String>[];
    List<AccountBlock> pairedInfos = const <AccountBlock>[];
    String message = '';
    final List<String> suppressedHashes = <String>[];

    for (final AccountBlock block in blocks) {
      final bool isReceive = BlockUtils.isReceiveBlock(block.blockType);
      if (!isReceive) {
        continue;
      }
      final AccountBlock info = block.pairedAccountBlock ?? block;
      if (info.toAddress.toString() != selected) {
        continue;
      }
      if (_isZapBlockSeen(uiPrefs, selected, block, info)) {
        continue;
      }
      final ZapDecodeResult? decoded = ZapMessageCodec.decode(
        info.data,
        allowLegacyUtf8: false,
      );
      if (decoded == null || !decoded.hasMagicPrefix) {
        continue;
      }
      final String hashStr = block.hash.toString();
      final String candidateSender = info.address.toString();
      // Only auto-open the Zap arrival modal for saved contacts or own
      // wallet addresses; unknown senders stay quietly in Activity (still
      // clickable via the row's Message button).
      if (_knownZapSenderLabel(uiPrefs, candidateSender) == null) {
        _sessionCelebratedZapHashes.add(hashStr);
        suppressedHashes.add(hashStr);
        continue;
      }

      // Group paired ZNN + QSR zap blocks from the same sender within 2
      // minutes, tolerating unconfirmed (ts == 0) legs and never merging two
      // blocks of the same token or with distinct messages.
      int candidateTsMs = _zapPairTimestampMs(block, info);
      final List<String> candidateHashes = <String>[hashStr];
      final List<AccountBlock> candidateInfos = <AccountBlock>[info];
      final Set<TokenStandard> pairedTokens = <TokenStandard>{
        info.tokenStandard,
      };
      String candidateMessage = decoded.message;

      for (final AccountBlock other in blocks) {
        final String otherHash = other.hash.toString();
        if (otherHash == hashStr ||
            !BlockUtils.isReceiveBlock(other.blockType)) {
          continue;
        }
        final AccountBlock otherInfo = other.pairedAccountBlock ?? other;
        if (otherInfo.toAddress.toString() != selected ||
            otherInfo.address.toString() != candidateSender) {
          continue;
        }
        if (_isZapBlockSeen(uiPrefs, selected, other, otherInfo)) {
          continue;
        }
        if (pairedTokens.contains(otherInfo.tokenStandard)) {
          continue;
        }
        final int otherTsMs = _zapPairTimestampMs(other, otherInfo);
        if (!_isWithinZapPairingWindow(
          candidateTsMs,
          otherTsMs,
          nowMs: nowMs,
        )) {
          continue;
        }
        final ZapDecodeResult? otherDecoded = ZapMessageCodec.decode(
          otherInfo.data,
          allowLegacyUtf8: false,
        );
        if (otherDecoded == null || !otherDecoded.hasMagicPrefix) {
          continue;
        }
        if (!_canPairZapMessages(candidateMessage, otherDecoded)) {
          continue;
        }
        candidateHashes.add(otherHash);
        candidateInfos.add(otherInfo);
        pairedTokens.add(otherInfo.tokenStandard);
        if (candidateTsMs == 0 && otherTsMs > 0) {
          candidateTsMs = otherTsMs;
        }
        if (candidateMessage.isEmpty && otherDecoded.hasMessage) {
          candidateMessage = otherDecoded.message;
        }
      }

      // If this is an unpaired marker-only block (e.g. the QSR leg of a
      // dual-coin Zap) matching a recently displayed, still-unmatched companion
      // leg from the same sender within the pairing window, consume that
      // unmatched leg, suppress popping a second empty modal, and keep
      // scanning for any other unseen Zap.
      if (candidateHashes.length == 1 &&
          !decoded.hasMessage &&
          _consumeMatchingUnmatchedZapLeg(
            uiPrefs,
            selected,
            blocks,
            block,
            info,
            nowMs: nowMs,
          )) {
        _sessionCelebratedZapHashes.add(hashStr);
        suppressedHashes.add(hashStr);
        continue;
      }

      senderAddress = candidateSender;
      primaryTsMs = candidateTsMs;
      groupHashes = candidateHashes;
      pairedInfos = candidateInfos;
      message = candidateMessage;
      break;
    }

    if (suppressedHashes.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(uiPrefs.markZapHashesSeen(selected, suppressedHashes));
      });
      SchedulerBinding.instance.ensureVisualUpdate();
    }

    if (senderAddress == null || groupHashes.isEmpty) {
      return;
    }

    // Check whether this same snapshot contains another unseen zap from a
    // known sender (beyond `groupHashes`) so it can be queued once this modal
    // closes.
    final Set<String> groupHashSet = groupHashes.toSet();
    bool hasAdditionalUnseenZaps = false;
    for (final AccountBlock block in blocks) {
      if (!BlockUtils.isReceiveBlock(block.blockType)) {
        continue;
      }
      final AccountBlock info = block.pairedAccountBlock ?? block;
      if (info.toAddress.toString() != selected) {
        continue;
      }
      final String hashStr = block.hash.toString();
      if (groupHashSet.contains(hashStr) ||
          _isZapBlockSeen(uiPrefs, selected, block, info)) {
        continue;
      }
      final ZapDecodeResult? decoded = ZapMessageCodec.decode(
        info.data,
        allowLegacyUtf8: false,
      );
      if (decoded != null &&
          decoded.hasMagicPrefix &&
          _knownZapSenderLabel(uiPrefs, info.address.toString()) != null) {
        hasAdditionalUnseenZaps = true;
        break;
      }
    }

    final String amountDisplay = _formatZapAmountDisplay(pairedInfos);
    final String resolvedSender = senderAddress;

    _zapModalPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _zapModalPending = false;
      if (!mounted || !context.mounted) {
        _deferredZapSelectedAddress = null;
        _deferredZapBlocks = null;
        return;
      }
      if (kSelectedAddress != selected) {
        if (_deferredZapSelectedAddress == selected) {
          _deferredZapSelectedAddress = null;
          _deferredZapBlocks = null;
        } else if (!_zapModalOpen &&
            _deferredZapSelectedAddress != null &&
            _deferredZapSelectedAddress == kSelectedAddress &&
            _deferredZapBlocks != null) {
          final List<AccountBlock> pendingForCurrent = _deferredZapBlocks!;
          _deferredZapSelectedAddress = null;
          _deferredZapBlocks = null;
          final AppUiPreferencesNotifier? currentPrefs =
              _tryReadProvider<AppUiPreferencesNotifier>(context);
          if (currentPrefs != null) {
            _checkForUnseenZapArrival(context, currentPrefs, pendingForCurrent);
          }
        }
        return;
      }
      if (_zapModalOpen) {
        final _LiveZapModalState? activeModal = _activeZapModal;
        if (activeModal != null) {
          _absorbPairedBlocksIntoLiveState(
            uiPrefs,
            selected,
            blocks,
            activeModal,
          );
        }
        _deferZapBlocks(selected, blocks);
        return;
      }
      _sessionCelebratedZapHashes.addAll(groupHashes);
      unawaited(uiPrefs.markZapHashesSeen(selected, groupHashes));
      if (hasAdditionalUnseenZaps) {
        _deferZapBlocks(selected, blocks);
      }
      final _LiveZapModalState liveState = _LiveZapModalState(
        selectedAddress: selected,
        senderAddress: resolvedSender,
        referenceTsMs: primaryTsMs,
        blockHashes: groupHashes,
        pairedInfos: pairedInfos,
        initialAmountDisplay: amountDisplay,
        initialMessage: message,
      );
      if (_deferredZapSelectedAddress == selected &&
          _deferredZapBlocks != null) {
        _absorbPairedBlocksIntoLiveState(
          uiPrefs,
          selected,
          _deferredZapBlocks!,
          liveState,
        );
      }
      _triggerZapBurstOverlay(context);
      unawaited(
        _showZapMessageModal(
          context,
          fromAddress: resolvedSender,
          amountDisplay: liveState.amountNotifier.value,
          message: liveState.messageNotifier.value,
          liveState: liveState,
        ),
      );
    });
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  void _triggerZapBurstOverlay(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context) ||
        WidgetsBinding.instance is! WidgetsFlutterBinding) {
      return;
    }
    final OverlayState? overlay = Overlay.maybeOf(context);
    if (overlay == null) {
      return;
    }
    late OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _ZapSparkBurstOverlay(
        onFinished: () {
          if (entry.mounted) {
            entry.remove();
          }
        },
      ),
    );
    overlay.insert(entry);
  }

  @override
  Widget build(BuildContext context) {
    final String? selectedAddress = kSelectedAddress;
    final Address? parsed =
        selectedAddress != null && selectedAddress.isNotEmpty
        ? Address.parse(selectedAddress)
        : null;

    return MultiBlocProvider(
      providers: <SingleChildWidget>[
        BlocProvider<UncollectedPillarRewardsBloc>(
          create: (_) {
            final UncollectedPillarRewardsBloc bloc =
                UncollectedPillarRewardsBloc(zenon: zenon!);
            if (parsed != null) {
              bloc.add(FetchRequestData(address: parsed));
            }
            return bloc;
          },
        ),
        BlocProvider<UncollectedSentinelRewardsBloc>(
          create: (_) {
            final UncollectedSentinelRewardsBloc bloc =
                UncollectedSentinelRewardsBloc(zenon: zenon!);
            if (parsed != null) {
              bloc.add(FetchRequestData(address: parsed));
            }
            return bloc;
          },
        ),
        BlocProvider<UncollectedStakingRewardsBloc>(
          create: (_) {
            final UncollectedStakingRewardsBloc bloc =
                UncollectedStakingRewardsBloc(zenon: zenon!);
            if (parsed != null) {
              bloc.add(FetchRequestData(address: parsed));
            }
            return bloc;
          },
        ),
      ],
      child: Builder(builder: _buildContent),
    );
  }

  Widget _buildContent(BuildContext context) {
    final AppUiPreferencesNotifier uiPrefs = context
        .watch<AppUiPreferencesNotifier>();
    final FiatPriceService? fiatService = _tryReadProvider<FiatPriceService>(
      context,
      listen: true,
    );
    context.watch<SelectedAddressNotifier>();
    final String? selectedAddress = kSelectedAddress;
    if (selectedAddress != null &&
        selectedAddress.isNotEmpty &&
        selectedAddress != _lastRewardsAddress) {
      final bool shouldRefresh = _lastRewardsAddress != null;
      _lastRewardsAddress = selectedAddress;
      if (shouldRefresh) {
        final Address parsed = Address.parse(selectedAddress);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) {
            return;
          }
          context.read<UncollectedPillarRewardsBloc>().add(
            FetchRequestData(address: parsed),
          );
          context.read<UncollectedSentinelRewardsBloc>().add(
            FetchRequestData(address: parsed),
          );
          context.read<UncollectedStakingRewardsBloc>().add(
            FetchRequestData(address: parsed),
          );
        });
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _buildHeroBanner(context, uiPrefs, fiatService),
        const SizedBox(height: 12),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Expanded(flex: 16, child: _buildActivityCard(context, uiPrefs)),
              const SizedBox(width: 12),
              Expanded(
                flex: 10,
                child: _buildRightSidebar(context, uiPrefs, fiatService),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildHeroBanner(
    BuildContext context,
    AppUiPreferencesNotifier uiPrefs,
    FiatPriceService? fiatService,
  ) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final String selected = kSelectedAddress ?? '';
    final String addressLabel = selected.isNotEmpty
        ? ZenonAddressUtils.getLabel(selected)
        : context.l10n.addressNumber(1);
    final String shortAddr = _shorten(selected);

    return SyriusHeroBanner(
      child: BlocBuilder<MultipleBalanceBloc, MultipleBalanceState>(
        builder: (BuildContext context, MultipleBalanceState balState) {
          final AccountInfo? info = balState.data?[selected];
          final BigInt znnRaw = info?.znn() ?? BigInt.zero;
          final BigInt qsrRaw = info?.qsr() ?? BigInt.zero;
          if (selected.isNotEmpty && info != null) {
            _maybeFlashBalances(
              address: selected,
              znnRaw: znnRaw,
              qsrRaw: qsrRaw,
            );
          }

          final String znnFormatted = _formatBalance(
            znnRaw,
            kZnnCoin.decimals,
            hidden: uiPrefs.hideBalances,
          );
          final String qsrFormatted = _formatBalance(
            qsrRaw,
            kQsrCoin.decimals,
            hidden: uiPrefs.hideBalances,
          );

          final String? znnUsdText =
              !uiPrefs.hideBalances && uiPrefs.showFiatValues
              ? fiatService?.formatTokenUsd(
                  tokenStandard: kZnnCoin.tokenStandard,
                  rawAmount: znnRaw,
                  decimals: kZnnCoin.decimals,
                )
              : null;
          final String? qsrUsdText =
              !uiPrefs.hideBalances && uiPrefs.showFiatValues
              ? fiatService?.formatTokenUsd(
                  tokenStandard: kQsrCoin.tokenStandard,
                  rawAmount: qsrRaw,
                  decimals: kQsrCoin.decimals,
                )
              : null;
          final double? totalUsd = uiPrefs.showFiatValues
              ? fiatService?.totalDualCoinUsd(znnRaw: znnRaw, qsrRaw: qsrRaw)
              : null;
          final String? totalUsdText =
              !uiPrefs.showFiatValues || totalUsd == null
              ? null
              : uiPrefs.hideBalances
              ? '≈ ••••'
              : FiatPriceService.formatUsd(totalUsd, approximate: true);

          return Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          addressLabel.toUpperCase(),
                          style: tokens.microLabelStyle(
                            color: tokens.textSecondary,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          shortAddr,
                          style: tokens.monoStyle(
                            fontSize: 12.5,
                            color: tokens.textSecondary,
                          ),
                        ),
                        const SizedBox(width: 4),
                        _IconMicroButton(
                          icon: _copiedAddress
                              ? Icons.check_rounded
                              : Icons.copy_rounded,
                          color: _copiedAddress
                              ? tokens.znnInk
                              : tokens.textMuted,
                          tooltip: _copiedAddress
                              ? context.l10n.copiedToClipboard
                              : context.l10n.copyAddress,
                          onTap: selected.isEmpty
                              ? null
                              : () {
                                  unawaited(
                                    Clipboard.setData(
                                      ClipboardData(text: selected),
                                    ),
                                  );
                                  _copiedResetTimer?.cancel();
                                  setState(() => _copiedAddress = true);
                                  _copiedResetTimer = Timer(
                                    const Duration(milliseconds: 1600),
                                    () {
                                      if (mounted) {
                                        setState(() => _copiedAddress = false);
                                      }
                                    },
                                  );
                                },
                        ),
                        _buildAddressSwitcher(context, tokens),
                        if (!uiPrefs.hideBalances) ...<Widget>[
                          const SizedBox(width: 4),
                          _IconMicroButton(
                            icon: Icons.visibility_outlined,
                            color: tokens.textMuted,
                            tooltip: context.l10n.hideBalances,
                            onTap: uiPrefs.toggleHideBalances,
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 6),
                    _buildValueFlashContainer(
                      controller: _znnFlashController,
                      flashColor: tokens.znnBrand,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.baseline,
                            textBaseline: TextBaseline.alphabetic,
                            children: <Widget>[
                              Text(
                                znnFormatted,
                                style: tokens.monoStyle(
                                  fontSize: 34,
                                  fontWeight: FontWeight.w500,
                                  color: tokens.textPrimary,
                                  letterSpacing: uiPrefs.hideBalances
                                      ? 2.4
                                      : -0.68,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                kZnnCoin.symbol,
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w500,
                                  color: tokens.znnInk,
                                ),
                              ),
                              if (znnUsdText != null) ...<Widget>[
                                const SizedBox(width: 10),
                                Text(
                                  znnUsdText,
                                  style: tokens.monoStyle(
                                    color: tokens.textMuted,
                                  ),
                                ),
                              ],
                            ],
                          ),
                          if (uiPrefs.hideBalances) ...<Widget>[
                            const SizedBox(width: 12),
                            _HiddenBalanceEye(
                              tooltip: context.l10n.hideBalances,
                              onReveal: uiPrefs.toggleHideBalances,
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 2),
                    _buildValueFlashContainer(
                      controller: _qsrFlashController,
                      flashColor: tokens.znnBrand,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: <Widget>[
                          Text(
                            qsrFormatted,
                            style: tokens.monoStyle(
                              fontSize: 18,
                              color: tokens.textSecondary,
                              letterSpacing: uiPrefs.hideBalances ? 1.4 : null,
                            ),
                          ),
                          const SizedBox(width: 7),
                          Text(
                            kQsrCoin.symbol,
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w500,
                              color: tokens.qsrInk,
                            ),
                          ),
                          if (qsrUsdText != null) ...<Widget>[
                            const SizedBox(width: 10),
                            Text(
                              qsrUsdText,
                              style: tokens.monoStyle(color: tokens.textMuted),
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (totalUsdText != null) ...<Widget>[
                      const SizedBox(height: 4),
                      Text(
                        totalUsdText,
                        style: tokens.monoStyle(color: tokens.textSecondary),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 24),
              SizedBox(
                width: 220,
                child: _buildPlasmaSummary(context, tokens, selected),
              ),
              const SizedBox(width: 24),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  SyriusGradientButton(
                    label: context.l10n.send,
                    icon: Icons.arrow_upward_rounded,
                    height: 38,
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                    onPressed: () => _openTransfer(context, TransferMode.send),
                  ),
                  SyriusPillButton(
                    label: context.l10n.receive,
                    icon: Icons.arrow_downward_rounded,
                    height: 38,
                    onPressed: () =>
                        _openTransfer(context, TransferMode.receive),
                  ),
                  SyriusPillButton(
                    label: context.l10n.zap,
                    icon: Icons.bolt_rounded,
                    height: 38,
                    onPressed: () => _openTransfer(context, TransferMode.zap),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildValueFlashContainer({
    required AnimationController controller,
    required Color flashColor,
    required Widget child,
  }) {
    return AnimatedBuilder(
      animation: controller,
      builder: (BuildContext context, Widget? inner) {
        final double t = controller.value;
        final double alpha = (t > 0 && t < 1) ? (1 - t) * 0.22 : 0;
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          transform: Matrix4.translationValues(-6, 0, 0),
          decoration: BoxDecoration(
            color: alpha > 0
                ? flashColor.withValues(alpha: alpha)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
          ),
          child: inner,
        );
      },
      child: child,
    );
  }

  Widget _buildAddressSwitcher(BuildContext context, SyriusThemeTokens tokens) {
    final List<String> addresses = kDefaultAddressList
        .whereType<String>()
        .toList();
    if (addresses.isEmpty) {
      return const SizedBox.shrink();
    }
    return SyriusPopupMenuButton<String>(
      tooltip: context.l10n.addresses,
      onSelected: (String addr) => _switchActiveAddress(context, addr),
      options: addresses.map((String addr) {
        final bool isCurrent = addr == kSelectedAddress;
        return SyriusPopupMenuOption<String>(
          value: addr,
          label: ZenonAddressUtils.getLabel(addr),
          trailing: _shorten(addr),
          icon: isCurrent ? Icons.check_circle_rounded : Icons.circle_outlined,
          selected: isCurrent,
        );
      }).toList(),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Icon(
          Icons.keyboard_arrow_down_rounded,
          size: 16,
          color: tokens.textMuted,
        ),
      ),
    );
  }

  Widget _buildPlasmaSummary(
    BuildContext context,
    SyriusThemeTokens tokens,
    String selectedAddress,
  ) {
    final PlasmaStatsBloc? plasmaBloc = _tryReadProvider<PlasmaStatsBloc>(
      context,
    );
    if (plasmaBloc == null) {
      return const SizedBox.shrink();
    }
    return BlocBuilder<PlasmaStatsBloc, InfiniteListState<PlasmaInfoWrapper>>(
      builder:
          (BuildContext context, InfiniteListState<PlasmaInfoWrapper> state) {
            final List<PlasmaInfoWrapper> entries =
                state.data ?? const <PlasmaInfoWrapper>[];
            PlasmaInfoWrapper? match;
            for (final PlasmaInfoWrapper item in entries) {
              if (item.address == selectedAddress) {
                match = item;
                break;
              }
            }
            match ??= entries.isNotEmpty ? entries.first : null;
            final int currentPlasma = match?.plasmaInfo.currentPlasma ?? 0;
            final int maxPlasma = math.max(
              match?.plasmaInfo.maxPlasma ?? kPlasmaHighThreshold,
              1,
            );
            final double progress = (currentPlasma / maxPlasma).clamp(0.0, 1.0);
            final int estimatedSends = currentPlasma ~/ minPlasmaAmount.toInt();
            final PlasmaTier tier = classifyPlasmaTier(currentPlasma);
            final String levelLabel = switch (tier) {
              PlasmaTier.high => 'HIGH',
              PlasmaTier.average => 'AVERAGE',
              PlasmaTier.low => 'LOW',
              PlasmaTier.insufficient => 'NONE',
            };

            return MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                onTap: () => widget.changePage?.call(Tabs.plasma),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: <Widget>[
                        Text(
                          context.l10n.plasma.toUpperCase(),
                          style: tokens.microLabelStyle(),
                        ),
                        Text(
                          levelLabel,
                          style: tokens.microLabelStyle(
                            color: tier != PlasmaTier.insufficient
                                ? tokens.textSecondary
                                : tokens.textMuted,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    SyriusPlasmaBar(progress: progress),
                    const SizedBox(height: 6),
                    Text(
                      context.l10n.enoughForAboutSends(estimatedSends),
                      style: TextStyle(
                        fontSize: 13,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
    );
  }

  Widget _buildActivityCard(
    BuildContext context,
    AppUiPreferencesNotifier uiPrefs,
  ) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool isAll = _isAllAddressesFilter(context);
    final List<String> addresses = kDefaultAddressList
        .whereType<String>()
        .toList();
    final List<SyriusPopupMenuOption<String>> filterOptions =
        <SyriusPopupMenuOption<String>>[
          SyriusPopupMenuOption<String>(
            value: _kAllAddressesOption,
            label: context.l10n.allAddresses,
            selected: isAll,
          ),
          for (final String addr in addresses)
            SyriusPopupMenuOption<String>(
              value: addr,
              label: ZenonAddressUtils.getLabel(addr),
              trailing: _shorten(addr),
              selected: !isAll && addr == kSelectedAddress,
            ),
        ];

    return SyriusCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 14, 12),
            child: Row(
              children: <Widget>[
                Text(
                  context.l10n.activity,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: tokens.textPrimary,
                  ),
                ),
                const Spacer(),
                SyriusPopupMenuButton<String>(
                  key: const Key('dashboard_activity_filter_button'),
                  options: filterOptions,
                  onSelected: (String selection) {
                    if (selection == _kAllAddressesOption) {
                      _setAllAddressesFilter(context, true);
                      context.read<LatestTransactionsBloc>().add(
                        const InfiniteListRefreshRequested(),
                      );
                    } else {
                      _setAllAddressesFilter(context, false);
                      if (selection != kSelectedAddress) {
                        _switchActiveAddress(context, selection);
                      } else {
                        context.read<LatestTransactionsBloc>().add(
                          InfiniteListRefreshRequested(
                            address: Address.parse(selection),
                          ),
                        );
                      }
                    }
                  },
                  child: Container(
                    height: 28,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: tokens.surfaceElevated,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: tokens.border),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          isAll
                              ? context.l10n.allAddresses
                              : ZenonAddressUtils.getLabel(
                                  kSelectedAddress ?? '',
                                ),
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                            color: tokens.textSecondary,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 14,
                          color: tokens.textMuted,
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
            child:
                BlocConsumer<
                  LatestTransactionsBloc,
                  InfiniteListState<AccountBlock>
                >(
                  listenWhen:
                      (
                        InfiniteListState<AccountBlock> prev,
                        InfiniteListState<AccountBlock> curr,
                      ) =>
                          !identical(prev.data, curr.data) ||
                          prev.status != curr.status,
                  listener:
                      (
                        BuildContext context,
                        InfiniteListState<AccountBlock> state,
                      ) {
                        if (state.status == InfiniteListStatus.success) {
                          _handleActivitySnapshot(
                            context,
                            uiPrefs,
                            state.data ?? const <AccountBlock>[],
                          );
                        }
                      },
                  builder:
                      (
                        BuildContext context,
                        InfiniteListState<AccountBlock> state,
                      ) {
                        final List<AccountBlock> loaded =
                            state.data ?? const <AccountBlock>[];
                        if (state.status == InfiniteListStatus.success &&
                            (!_activityInitialized ||
                                (kSelectedAddress != null &&
                                    !uiPrefs.hasInitializedSeenZapsFor(
                                      kSelectedAddress!,
                                    )))) {
                          _handleActivitySnapshot(context, uiPrefs, loaded);
                        }
                        return switch (state.status) {
                          InfiniteListStatus.initial =>
                            const SyriusLoadingWidget(),
                          InfiniteListStatus.failure when loaded.isEmpty =>
                            SyriusErrorWidget(state.error!),
                          InfiniteListStatus.failure ||
                          InfiniteListStatus.success => _buildActivityList(
                            context,
                            tokens,
                            uiPrefs,
                            loaded,
                            hasReachedMax: state.hasReachedMax,
                            hasLoadMoreError:
                                state.status == InfiniteListStatus.failure,
                          ),
                        };
                      },
                ),
          ),
        ],
      ),
    );
  }

  Widget _buildActivityList(
    BuildContext context,
    SyriusThemeTokens tokens,
    AppUiPreferencesNotifier uiPrefs,
    List<AccountBlock> blocks, {
    required bool hasReachedMax,
    bool hasLoadMoreError = false,
  }) {
    if (blocks.isEmpty) {
      return SyriusEmptyState(message: context.l10n.noneYet);
    }

    return SyriusPaginatedListView(
      itemCount: blocks.length,
      hasReachedMax: hasReachedMax,
      hasLoadMoreError: hasLoadMoreError,
      isLoadingMore: context
          .read<LatestTransactionsBloc>()
          .isLoadingMoreListenable,
      dataIdentity: blocks,
      separatorBuilder: (_, _) => const SyriusDivider(),
      onLoadMore: () {
        if (_isAllAddressesFilter(context) || kSelectedAddress != null) {
          context.read<LatestTransactionsBloc>().add(
            InfiniteListMoreRequested(address: _activityQueryAddress(context)),
          );
        }
      },
      itemBuilder: (BuildContext context, int index) {
        final AccountBlock block = blocks[index];
        final bool isRising = _risingActivityHashes.contains(
          block.hash.toString(),
        );
        final Widget row = _buildActivityRow(context, tokens, uiPrefs, block);
        if (!isRising) {
          return row;
        }
        return _RisingActivityRow(
          key: ValueKey<String>('rise_${block.hash}'),
          highlightColor: tokens.znnBrand,
          child: row,
        );
      },
    );
  }

  Widget _buildActivityRow(
    BuildContext context,
    SyriusThemeTokens tokens,
    AppUiPreferencesNotifier uiPrefs,
    AccountBlock txBlock,
  ) {
    final bool isReceive = BlockUtils.isReceiveBlock(txBlock.blockType);
    final AccountBlock info = (isReceive && txBlock.pairedAccountBlock != null)
        ? txBlock.pairedAccountBlock!
        : txBlock;

    final ZapDecodeResult? zapDecoded = ZapMessageCodec.decode(info.data);
    final _ActivityMeta meta = _classifyActivity(
      context,
      tokens,
      info: info,
      isReceive: isReceive,
      isZap: zapDecoded != null,
    );

    final Address counterparty = isReceive ? info.address : info.toAddress;
    final String cpString = counterparty.toString();
    final String? contactLabel = meta.subtitle != null
        ? null
        : (uiPrefs.contactLabelFor(cpString) ??
              (kAddressLabelMap.containsKey(cpString)
                  ? kAddressLabelMap[cpString]
                  : null));

    final String symbol = info.token?.symbol ?? kZnnCoin.symbol;
    final int decimals = info.token?.decimals ?? kZnnCoin.decimals;
    final String sign = info.amount == BigInt.zero
        ? ''
        : isReceive
        ? '+ '
        : '− ';
    final String amountText = uiPrefs.hideBalances
        ? '•••• $symbol'
        : '$sign${_formatRawAmount(info.amount, decimals)} $symbol';

    final int tsMs = info.confirmationTimestampMs;
    final String timeAgo = _formatRelativeTime(context, tsMs);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: 112,
            child: Row(
              children: <Widget>[
                Icon(meta.icon, size: 15, color: meta.color),
                const SizedBox(width: 9),
                Flexible(
                  child: Text(
                    meta.label,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      color: meta.tintLabel ? meta.color : tokens.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: Row(
              children: <Widget>[
                if (contactLabel != null) ...<Widget>[
                  Text(
                    contactLabel,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      color: tokens.textPrimary,
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                Flexible(
                  child: Text(
                    meta.subtitle ?? _shorten(cpString),
                    overflow: TextOverflow.ellipsis,
                    style: tokens.monoStyle(
                      color: contactLabel != null
                          ? tokens.textMuted
                          : tokens.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Text(
            amountText,
            style: tokens.monoStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w500,
              color: uiPrefs.hideBalances || info.amount == BigInt.zero
                  ? tokens.textSecondary
                  : tokens.textPrimary,
            ),
          ),
          SizedBox(
            width: 68,
            child: Text(
              timeAgo,
              textAlign: TextAlign.right,
              style: tokens.monoStyle(fontSize: 12.5, color: tokens.textMuted),
            ),
          ),
          const SizedBox(width: 14),
          if (zapDecoded != null && zapDecoded.hasMessage)
            SyriusPillButton(
              label: context.l10n.message,
              compact: true,
              height: 26,
              onPressed: () => _showZapMessageModal(
                context,
                fromAddress: info.address.toString(),
                amountDisplay:
                    '${_formatRawAmount(info.amount, decimals)} $symbol',
                message: zapDecoded.message,
              ),
            )
          else
            _IconMicroButton(
              icon: Icons.open_in_new_rounded,
              tooltip: context.l10n.explorer,
              onTap: () {
                final String base = uiPrefs.selectedExplorer;
                unawaited(
                  NavigationUtils.openUrl('$base/transaction/${info.hash}'),
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _buildRightSidebar(
    BuildContext context,
    AppUiPreferencesNotifier uiPrefs,
    FiatPriceService? fiatService,
  ) {
    final InFlightTxTracker? tracker = _tryReadProvider<InFlightTxTracker>(
      context,
      listen: true,
    );
    final List<InFlightTx> inFlight =
        tracker?.activeForAddress(kSelectedAddress) ?? const <InFlightTx>[];
    if (inFlight.isNotEmpty && !_hadInFlightTx) {
      _hadInFlightTx = true;
      _pendingExpanded = true;
    } else if (inFlight.isEmpty && _hadInFlightTx) {
      _hadInFlightTx = false;
      _pendingExpanded = false;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _buildToCollectCard(context, uiPrefs, fiatService),
        const SizedBox(height: 12),
        _buildTokensAccordionCard(context, uiPrefs),
        if (inFlight.isNotEmpty) ...<Widget>[
          const SizedBox(height: 12),
          if (_pendingExpanded)
            Expanded(child: _buildInFlightPendingCard(context, inFlight))
          else
            _buildInFlightPendingCard(context, inFlight),
        ],
      ],
    );
  }

  Widget _buildToCollectCard(
    BuildContext context,
    AppUiPreferencesNotifier uiPrefs,
    FiatPriceService? fiatService,
  ) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final String? activeAddress = kSelectedAddress;
    final UncollectedPillarRewardsBloc pillarBloc = context
        .watch<UncollectedPillarRewardsBloc>();
    final UncollectedSentinelRewardsBloc sentinelBloc = context
        .watch<UncollectedSentinelRewardsBloc>();
    final UncollectedStakingRewardsBloc stakeBloc = context
        .watch<UncollectedStakingRewardsBloc>();
    final FetchState<UncollectedReward> pillarState = pillarBloc.state;
    final FetchState<UncollectedReward> sentinelState = sentinelBloc.state;
    final FetchState<UncollectedReward> stakeState = stakeBloc.state;

    BigInt totalZnn = BigInt.zero;
    BigInt totalQsr = BigInt.zero;
    bool hasPillar = false;
    bool hasSentinel = false;
    bool hasStaking = false;

    if (activeAddress != null &&
        pillarState is FetchPopulated<UncollectedReward> &&
        pillarBloc.loadedAddress?.toString() == activeAddress) {
      totalZnn += pillarState.data.znnAmount;
      totalQsr += pillarState.data.qsrAmount;
      hasPillar =
          pillarState.data.znnAmount > BigInt.zero ||
          pillarState.data.qsrAmount > BigInt.zero;
    }
    if (activeAddress != null &&
        sentinelState is FetchPopulated<UncollectedReward> &&
        sentinelBloc.loadedAddress?.toString() == activeAddress) {
      totalZnn += sentinelState.data.znnAmount;
      totalQsr += sentinelState.data.qsrAmount;
      hasSentinel =
          sentinelState.data.znnAmount > BigInt.zero ||
          sentinelState.data.qsrAmount > BigInt.zero;
    }
    if (activeAddress != null &&
        stakeState is FetchPopulated<UncollectedReward> &&
        stakeBloc.loadedAddress?.toString() == activeAddress) {
      totalZnn += stakeState.data.znnAmount;
      totalQsr += stakeState.data.qsrAmount;
      hasStaking =
          stakeState.data.znnAmount > BigInt.zero ||
          stakeState.data.qsrAmount > BigInt.zero;
    }

    final bool hasAny = hasPillar || hasSentinel || hasStaking;
    final String znnStr = uiPrefs.hideBalances
        ? '••••'
        : _formatRawAmount(totalZnn, kZnnCoin.decimals);
    final String qsrStr = uiPrefs.hideBalances
        ? '••••'
        : _formatRawAmount(totalQsr, kQsrCoin.decimals);
    final double? rewardsUsd =
        hasAny && !uiPrefs.hideBalances && uiPrefs.showFiatValues
        ? fiatService?.totalDualCoinUsd(znnRaw: totalZnn, qsrRaw: totalQsr)
        : null;
    final String? rewardsUsdText = rewardsUsd != null
        ? FiatPriceService.formatUsd(rewardsUsd, approximate: true)
        : null;

    return SyriusCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
      child: Row(
        children: <Widget>[
          Text(
            context.l10n.toCollect,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: tokens.textPrimary,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: RichText(
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
              text: TextSpan(
                style: tokens.monoStyle(
                  fontSize: 12.5,
                  color: hasAny ? tokens.textSecondary : tokens.textMuted,
                ),
                children: <InlineSpan>[
                  TextSpan(text: '$znnStr ZNN · $qsrStr QSR'),
                  if (rewardsUsdText != null)
                    TextSpan(
                      text: '  $rewardsUsdText',
                      style: tokens.monoStyle(
                        fontSize: 12,
                        color: tokens.textMuted,
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 10),
          SyriusPillButton(
            label: context.l10n.collectAll,
            compact: true,
            isLoading: _collectingAll,
            onPressed: hasAny && activeAddress != null
                ? () => _collectAllRewards(
                    context,
                    address: activeAddress,
                    hasPillar: hasPillar,
                    hasSentinel: hasSentinel,
                    hasStaking: hasStaking,
                  )
                : null,
          ),
        ],
      ),
    );
  }

  Future<void> _collectAllRewards(
    BuildContext context, {
    required String address,
    required bool hasPillar,
    required bool hasSentinel,
    required bool hasStaking,
  }) async {
    if (_collectingAll) {
      return;
    }
    setState(() => _collectingAll = true);
    final InFlightTxTracker? tracker = _tryReadProvider<InFlightTxTracker>(
      context,
    );
    final SendTransactionBloc txBloc = SendTransactionBloc();
    final List<(AccountBlockTemplate, String)> requests =
        <(AccountBlockTemplate, String)>[
          if (hasPillar)
            (
              zenon!.embedded.pillar.collectReward(),
              context.l10n.collectPillarRewards,
            ),
          if (hasSentinel)
            (
              zenon!.embedded.sentinel.collectReward(),
              context.l10n.collectSentinelRewards,
            ),
          if (hasStaking)
            (
              zenon!.embedded.stake.collectReward(),
              context.l10n.collectStakingRewards,
            ),
        ];

    try {
      for (final (AccountBlockTemplate block, String reason) in requests) {
        final String? trackId = tracker?.trackSending(
          fromAddress: address,
          label: reason,
        );
        final Future<SendTransactionState> resultFuture = txBloc.stream
            .firstWhere(
              (SendTransactionState s) =>
                  s.status == SendTransactionStatus.success ||
                  s.status == SendTransactionStatus.failure,
            );
        txBloc.add(
          SendTransactionInitiateFromBlock(
            block: block,
            fromAddress: address,
            reasonForGeneratingPlasma: reason,
            inFlightTrackerId: trackId,
          ),
        );
        final SendTransactionState result = await resultFuture;
        if (result.status == SendTransactionStatus.failure) {
          if (trackId != null) {
            tracker?.markFailed(trackId, error: result.error);
          }
          if (result.error != null) {
            await NotificationUtils.sendNotificationError(
              result.error!,
              reason,
            );
          }
          break;
        }
        if (trackId != null && result.data != null) {
          tracker?.markBroadcast(trackId, hash: result.data!.hash);
        }
      }
      if (mounted && context.mounted && kSelectedAddress == address) {
        final Address parsed = Address.parse(address);
        if (hasPillar) {
          context.read<UncollectedPillarRewardsBloc>().add(
            FetchRequestData(address: parsed),
          );
        }
        if (hasSentinel) {
          context.read<UncollectedSentinelRewardsBloc>().add(
            FetchRequestData(address: parsed),
          );
        }
        if (hasStaking) {
          context.read<UncollectedStakingRewardsBloc>().add(
            FetchRequestData(address: parsed),
          );
        }
      }
    } finally {
      await txBloc.close();
      if (mounted) {
        setState(() => _collectingAll = false);
      }
    }
  }

  Widget _buildTokensAccordionCard(
    BuildContext context,
    AppUiPreferencesNotifier uiPrefs,
  ) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return BlocBuilder<MultipleBalanceBloc, MultipleBalanceState>(
      builder: (BuildContext context, MultipleBalanceState state) {
        final AccountInfo? info = state.data?[kSelectedAddress];
        final List<BalanceInfoListItem> heldZts =
            (info?.balanceInfoList ?? const <BalanceInfoListItem>[])
                .where(
                  (BalanceInfoListItem item) =>
                      item.token != null &&
                      item.balance != null &&
                      item.balance! > BigInt.zero &&
                      item.token!.tokenStandard != kZnnCoin.tokenStandard &&
                      item.token!.tokenStandard != kQsrCoin.tokenStandard,
                )
                .toList();

        return SyriusCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              InkWell(
                onTap: () => setState(() => _tokensExpanded = !_tokensExpanded),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 13,
                  ),
                  child: Row(
                    children: <Widget>[
                      Text(
                        context.l10n.tokens,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: tokens.textPrimary,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${heldZts.length}',
                        style: tokens.monoStyle(
                          fontSize: 12,
                          color: tokens.textMuted,
                        ),
                      ),
                      const Spacer(),
                      AnimatedRotation(
                        turns: _tokensExpanded ? 0.25 : 0,
                        duration: const Duration(milliseconds: 220),
                        curve: const Cubic(0.2, 0.8, 0.2, 1),
                        child: Icon(
                          Icons.chevron_right_rounded,
                          size: 17,
                          color: tokens.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (_tokensExpanded) ...<Widget>[
                const SyriusDivider(),
                if (heldZts.isEmpty)
                  SyriusInlineEmptyStrip(message: context.l10n.noneYet)
                else
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 220),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Column(
                        children: heldZts.map((BalanceInfoListItem item) {
                          final Token token = item.token!;
                          final String amt = uiPrefs.hideBalances
                              ? '••••'
                              : _formatRawAmount(item.balance!, token.decimals);
                          return InkWell(
                            onTap: () => widget.changePage?.call(Tabs.tokens),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 8,
                              ),
                              child: Row(
                                children: <Widget>[
                                  SyriusTokenAvatar(
                                    symbol: token.symbol,
                                    color: ColorUtils.getTokenColor(
                                      token.tokenStandard,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      token.symbol,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w500,
                                        color: tokens.textPrimary,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    amt,
                                    style: tokens.monoStyle(
                                      color: uiPrefs.hideBalances
                                          ? tokens.textSecondary
                                          : tokens.textPrimary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildInFlightPendingCard(
    BuildContext context,
    List<InFlightTx> inFlight,
  ) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return SyriusCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          InkWell(
            onTap: () => setState(() => _pendingExpanded = !_pendingExpanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
              child: Row(
                children: <Widget>[
                  Text(
                    context.l10n.pending,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: tokens.textPrimary,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${inFlight.length}',
                    style: tokens.monoStyle(
                      fontSize: 12,
                      color: tokens.textMuted,
                    ),
                  ),
                  const Spacer(),
                  AnimatedRotation(
                    turns: _pendingExpanded ? 0.25 : 0,
                    duration: const Duration(milliseconds: 220),
                    curve: const Cubic(0.2, 0.8, 0.2, 1),
                    child: Icon(
                      Icons.chevron_right_rounded,
                      size: 17,
                      color: tokens.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_pendingExpanded) ...<Widget>[
            const SyriusDivider(),
            Expanded(
              child: ListView.separated(
                padding: EdgeInsets.zero,
                itemCount: inFlight.length,
                separatorBuilder: (_, _) => const SyriusDivider(),
                itemBuilder: (BuildContext context, int index) {
                  final InFlightTx tx = inFlight[index];
                  return Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 11,
                    ),
                    child: Row(
                      children: <Widget>[
                        Icon(
                          Icons.arrow_upward_rounded,
                          size: 14,
                          color: tokens.textSecondary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            tx.label,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              color: tokens.textSecondary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        SyriusStatusBadge(
                          label: context.l10n.momentum,
                          tone: SyriusBadgeTone.info,
                          icon: Icons.schedule_rounded,
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _showZapMessageModal(
    BuildContext context, {
    required String fromAddress,
    required String amountDisplay,
    required String message,
    _LiveZapModalState? liveState,
  }) async {
    if (_zapModalOpen) {
      liveState?.dispose();
      return;
    }
    _zapModalOpen = true;
    _activeZapModal = liveState;
    final SyriusThemeTokens tokens = context.syriusTheme;
    final AppUiPreferencesNotifier? uiPrefs =
        _tryReadProvider<AppUiPreferencesNotifier>(context);
    final String? senderLabel = _knownZapSenderLabel(uiPrefs, fromAddress);
    bool navigatingToTransfer = false;
    try {
      await showSyriusBlurredDialog<void>(
        context: context,
        maxWidth: 460,
        builder: (BuildContext dialogContext) {
          return SyriusModalShell(
            title: context.l10n.zap,
            leadingIcon: Icons.bolt_rounded,
            leadingIconColor: tokens.pinkInk,
            actions: <Widget>[
              SyriusPillButton(
                label: context.l10n.zapBack,
                onPressed: () {
                  navigatingToTransfer = true;
                  Navigator.of(dialogContext).pop();
                  _openTransfer(
                    context,
                    TransferMode.zap,
                    recipientAddress: fromAddress,
                  );
                },
              ),
              SyriusGradientButton(
                label: context.l10n.nice,
                height: 36,
                onPressed: () => Navigator.of(dialogContext).pop(),
              ),
            ],
            child: _ZapModalBody(
              fromAddress: fromAddress,
              senderLabel: senderLabel,
              initialAmountDisplay: amountDisplay,
              initialMessage: message,
              liveState: liveState,
            ),
          );
        },
      );
    } finally {
      _zapModalOpen = false;
      if (identical(_activeZapModal, liveState)) {
        _activeZapModal = null;
      }
      if (liveState != null && uiPrefs != null) {
        _recordDisplayedUnmatchedZapLeg(uiPrefs, liveState);
      }
      if (liveState != null && !liveState.attachedToDialog) {
        liveState.dispose();
      }
      final String? deferredAddress = _deferredZapSelectedAddress;
      final List<AccountBlock>? deferredBlocks = _deferredZapBlocks;
      _deferredZapSelectedAddress = null;
      _deferredZapBlocks = null;
      if (!navigatingToTransfer &&
          mounted &&
          context.mounted &&
          deferredAddress != null &&
          deferredBlocks != null &&
          kSelectedAddress == deferredAddress) {
        final AppUiPreferencesNotifier? currentPrefs =
            _tryReadProvider<AppUiPreferencesNotifier>(context);
        if (currentPrefs != null) {
          _checkForUnseenZapArrival(context, currentPrefs, deferredBlocks);
        }
      }
    }
  }

  void _openTransfer(
    BuildContext context,
    TransferMode mode, {
    String? recipientAddress,
  }) {
    final ShellNavigationController? nav =
        _tryReadProvider<ShellNavigationController>(context);
    nav?.requestTransfer(mode: mode, recipientAddress: recipientAddress);
    widget.changePage?.call(Tabs.transfer);
  }

  void _switchActiveAddress(BuildContext context, String newAddress) {
    if (kSelectedAddress == newAddress) {
      return;
    }
    Provider.of<SelectedAddressNotifier>(
      context,
      listen: false,
    ).changeSelectedAddress(newAddress);
    _tryReadProvider<PlasmaBeneficiaryAddressCubit>(
      context,
    )?.changeAddress(newAddress);
    final Address parsed = Address.parse(newAddress);
    context.read<LatestTransactionsBloc>().add(
      InfiniteListRefreshRequested(address: _activityQueryAddress(context)),
    );
    _tryReadProvider<PendingTransactionsBloc>(
      context,
    )?.add(InfiniteListRefreshRequested(address: parsed));
    context.read<UncollectedPillarRewardsBloc>().add(
      FetchRequestData(address: parsed),
    );
    context.read<UncollectedSentinelRewardsBloc>().add(
      FetchRequestData(address: parsed),
    );
    context.read<UncollectedStakingRewardsBloc>().add(
      FetchRequestData(address: parsed),
    );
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

  _ActivityMeta _classifyActivity(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required AccountBlock info,
    required bool isReceive,
    required bool isZap,
  }) {
    if (isZap) {
      return _ActivityMeta(
        label: context.l10n.zap,
        icon: Icons.bolt_rounded,
        color: tokens.znnInk,
        tintLabel: true,
      );
    }

    final Address target = info.toAddress;
    final Address source = info.address;

    if (target == plasmaAddress || source == plasmaAddress) {
      final BlockData? decoded = _tryDecodeAbi(Definitions.plasma, info.data);
      final Object? beneficiary = decoded?.params['address'];
      final String? benAddr = beneficiary?.toString();
      final String plasmaSub = benAddr != null && benAddr.isNotEmpty
          ? '${context.l10n.plasma}, ${ZenonAddressUtils.getLabel(benAddr)}'
          : context.l10n.plasma;
      return _ActivityMeta(
        label: decoded?.function == 'Cancel'
            ? context.l10n.plasma
            : context.l10n.fused,
        icon: Icons.bolt_outlined,
        color: tokens.textSecondary,
        subtitle: plasmaSub,
      );
    }

    if (target == stakeAddress || source == stakeAddress) {
      if (isReceive) {
        return _ActivityMeta(
          label: context.l10n.reward,
          icon: Icons.monetization_on_outlined,
          color: tokens.znnInk,
          tintLabel: true,
          subtitle: context.l10n.stake,
        );
      }
      final BlockData? decoded = _tryDecodeAbi(Definitions.stake, info.data);
      String? durationSub;
      final Object? durationRaw = decoded?.params['durationInSec'];
      final int? durationSec = durationRaw is BigInt
          ? durationRaw.toInt()
          : durationRaw is int
          ? durationRaw
          : null;
      if (durationSec != null && durationSec > 0) {
        final int months = math.max(1, (durationSec / (30 * 86400)).round());
        durationSub = context.l10n.monthsCount(months);
      }
      return _ActivityMeta(
        label: decoded?.function == 'Cancel'
            ? context.l10n.stake
            : context.l10n.staked,
        icon: Icons.monetization_on_outlined,
        color: tokens.textSecondary,
        subtitle: durationSub,
      );
    }

    if (target == pillarAddress || source == pillarAddress) {
      final BlockData? decoded = _tryDecodeAbi(Definitions.pillar, info.data);
      final String? pillarName = decoded?.params['name']?.toString();
      if (isReceive) {
        return _ActivityMeta(
          label: context.l10n.reward,
          icon: Icons.monetization_on_outlined,
          color: tokens.znnInk,
          tintLabel: true,
          subtitle: pillarName != null && pillarName.isNotEmpty
              ? '${context.l10n.delegation}, $pillarName'
              : context.l10n.delegation,
        );
      }
      final bool isDelegate =
          decoded == null ||
          decoded.function == 'Delegate' ||
          decoded.function == 'Undelegate';
      return _ActivityMeta(
        label: isDelegate ? context.l10n.delegated : context.l10n.pillar,
        icon: Icons.layers_outlined,
        color: tokens.textSecondary,
        subtitle: pillarName != null && pillarName.isNotEmpty
            ? pillarName
            : null,
      );
    }

    if (target == sentinelAddress || source == sentinelAddress) {
      if (isReceive) {
        return _ActivityMeta(
          label: context.l10n.reward,
          icon: Icons.monetization_on_outlined,
          color: tokens.znnInk,
          tintLabel: true,
          subtitle: context.l10n.sentinel,
        );
      }
      return _ActivityMeta(
        label: context.l10n.sentinel,
        icon: Icons.shield_outlined,
        color: tokens.textSecondary,
        subtitle: context.l10n.sentinel,
      );
    }

    if (target == tokenAddress || source == tokenAddress) {
      final BlockData? decoded = _tryDecodeAbi(Definitions.token, info.data);
      final String? tokenSymbol = decoded?.params['tokenSymbol']?.toString();
      return _ActivityMeta(
        label: context.l10n.token,
        icon: Icons.toll_outlined,
        color: tokens.textSecondary,
        subtitle: tokenSymbol != null && tokenSymbol.isNotEmpty
            ? tokenSymbol
            : context.l10n.token,
      );
    }

    if (target == htlcAddress ||
        source == htlcAddress ||
        target == swapAddress ||
        source == swapAddress ||
        target == bridgeAddress ||
        source == bridgeAddress ||
        target == liquidityAddress ||
        source == liquidityAddress) {
      return _ActivityMeta(
        label: context.l10n.swap,
        icon: Icons.swap_horiz_rounded,
        color: isReceive ? tokens.znnInk : tokens.textSecondary,
        tintLabel: isReceive,
      );
    }

    if (target == acceleratorAddress || source == acceleratorAddress) {
      return _ActivityMeta(
        label: context.l10n.accelerator,
        icon: Icons.rocket_launch_outlined,
        color: isReceive ? tokens.znnInk : tokens.textSecondary,
        tintLabel: isReceive,
        subtitle: context.l10n.accelerator,
      );
    }

    if (isReceive) {
      return _ActivityMeta(
        label: context.l10n.received,
        icon: Icons.arrow_downward_rounded,
        color: tokens.znnInk,
        tintLabel: true,
      );
    }
    return _ActivityMeta(
      label: context.l10n.sent,
      icon: Icons.arrow_upward_rounded,
      color: tokens.textSecondary,
    );
  }

  static String _formatBalance(
    BigInt raw,
    int decimals, {
    required bool hidden,
  }) {
    if (hidden) {
      return '••••';
    }
    return _formatRawAmount(raw, decimals);
  }

  static String _formatRawAmount(BigInt raw, int decimals) {
    final String decimalStr = raw.addDecimals(decimals);
    final double? parsed = double.tryParse(decimalStr);
    if (parsed == null) {
      return decimalStr;
    }
    return _amountFormat.format(parsed);
  }

  static String _shorten(String address) {
    if (address.length <= 14) {
      return address;
    }
    return '${address.substring(0, 6)}…'
        '${address.substring(address.length - 4)}';
  }

  static String _formatRelativeTime(BuildContext context, int? timestampMs) {
    if (timestampMs == null) {
      return '';
    }
    final Duration diff = DateTime.now().difference(
      DateTime.fromMillisecondsSinceEpoch(timestampMs),
    );
    if (diff.inMinutes < 1) {
      return context.l10n.now;
    }
    if (diff.inHours < 1) {
      return '${diff.inMinutes} min';
    }
    if (diff.inDays < 1) {
      return '${diff.inHours} h';
    }
    return context.l10n.daysShortCount(diff.inDays);
  }
}

/// Animated blinking eye shown beside `•••• ZNN` when balances are hidden
/// (Screen 03 `#home-hidden`), looping frames 30..200 and playing the closing
/// frames on click before revealing balances.
class _HiddenBalanceEye extends StatefulWidget {
  const _HiddenBalanceEye({required this.tooltip, required this.onReveal});

  final String tooltip;
  final VoidCallback onReveal;

  @override
  State<_HiddenBalanceEye> createState() => _HiddenBalanceEyeState();
}

class _HiddenBalanceEyeState extends State<_HiddenBalanceEye>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  double _loopStart = 30 / 240;
  double _loopEnd = 200 / 240;
  bool _loaded = false;
  bool _closing = false;

  bool get _canLoop =>
      !MediaQuery.disableAnimationsOf(context) &&
      WidgetsBinding.instance is WidgetsFlutterBinding;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3400),
      value: 0.4,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onLoaded(LottieComposition composition) {
    final double totalFrames = math.max(
      composition.endFrame - composition.startFrame,
      1,
    );
    _loopStart = (30 / totalFrames).clamp(0.0, 0.85);
    _loopEnd = (200 / totalFrames).clamp(_loopStart + 0.05, 1.0);
    _controller.duration = composition.duration;
    _loaded = true;
    if (_canLoop && !_closing) {
      _controller.repeat(min: _loopStart, max: _loopEnd);
    } else {
      _controller.value = 0.4;
    }
  }

  Future<void> _handleTap() async {
    if (_closing) {
      return;
    }
    if (!_loaded || !_canLoop) {
      widget.onReveal();
      return;
    }
    _closing = true;
    try {
      await _controller.animateTo(
        1,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOut,
      );
    } on Object {
      // Ignore ticker cancellations if disposed mid-animation.
    }
    if (mounted) {
      widget.onReveal();
    }
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => unawaited(_handleTap()),
          child: SizedBox(
            width: 48,
            height: 34,
            child: OverflowBox(
              minWidth: 0,
              minHeight: 0,
              maxWidth: 140,
              maxHeight: 140,
              child: Lottie.asset(
                'assets/lottie/ic_anim_eye.json',
                controller: _controller,
                width: 140,
                height: 140,
                fit: BoxFit.contain,
                onLoaded: _onLoaded,
                errorBuilder: (_, _, _) => Icon(
                  Icons.visibility_outlined,
                  size: 20,
                  color: tokens.znnInk,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 6 px spring-rise animation for newly arrived Activity rows (`Screen 02`).
class _RisingActivityRow extends StatefulWidget {
  const _RisingActivityRow({
    required this.highlightColor,
    required this.child,
    super.key,
  });

  final Color highlightColor;
  final Widget child;

  @override
  State<_RisingActivityRow> createState() => _RisingActivityRowState();
}

class _RisingActivityRowState extends State<_RisingActivityRow>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 320),
    )..forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Animation<double> eased = CurvedAnimation(
      parent: _controller,
      curve: const Cubic(0.2, 0.8, 0.2, 1),
    );
    return AnimatedBuilder(
      animation: eased,
      builder: (BuildContext context, Widget? inner) {
        final double v = eased.value;
        return Transform.translate(
          offset: Offset(0, (1 - v) * 6),
          child: Opacity(
            opacity: v,
            child: ColoredBox(
              color: widget.highlightColor.withValues(alpha: (1 - v) * 0.16),
              child: inner,
            ),
          ),
        );
      },
      child: widget.child,
    );
  }
}

/// 28-spark 900 ms celebration overlay fired when an unseen incoming Zap
/// arrives (`Screen 06 #home-zap`).
class _ZapSparkBurstOverlay extends StatefulWidget {
  const _ZapSparkBurstOverlay({required this.onFinished});

  final VoidCallback onFinished;

  @override
  State<_ZapSparkBurstOverlay> createState() => _ZapSparkBurstOverlayState();
}

class _ZapSparkBurstOverlayState extends State<_ZapSparkBurstOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final List<_ZapSpark> _sparks;

  @override
  void initState() {
    super.initState();
    final math.Random rng = math.Random();
    _sparks = List<_ZapSpark>.generate(28, (int i) {
      final double angle =
          (i / 28) * 2 * math.pi + (rng.nextDouble() - 0.5) * 0.18;
      final double distance = 120 + rng.nextDouble() * 160;
      final double size = 4 + rng.nextDouble() * 4.5;
      return _ZapSpark(
        angle: angle,
        distance: distance,
        size: size,
        colorIndex: i % 3,
      );
    });
    _controller =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 900),
        )..addStatusListener((AnimationStatus status) {
          if (status == AnimationStatus.completed) {
            widget.onFinished();
          }
        });
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final List<Color> palette = <Color>[
      tokens.pinkBrand,
      tokens.znnBrand,
      tokens.qsrInk,
    ];
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (BuildContext context, _) {
          return CustomPaint(
            size: Size.infinite,
            painter: _ZapBurstPainter(
              progress: _controller.value,
              sparks: _sparks,
              palette: palette,
            ),
          );
        },
      ),
    );
  }
}

class _ZapSpark {
  const _ZapSpark({
    required this.angle,
    required this.distance,
    required this.size,
    required this.colorIndex,
  });

  final double angle;
  final double distance;
  final double size;
  final int colorIndex;
}

class _ZapBurstPainter extends CustomPainter {
  const _ZapBurstPainter({
    required this.progress,
    required this.sparks,
    required this.palette,
  });

  final double progress;
  final List<_ZapSpark> sparks;
  final List<Color> palette;

  @override
  void paint(Canvas canvas, Size size) {
    final Offset center = Offset(size.width / 2, size.height / 2);
    final double eased = const Cubic(0.16, 1, 0.3, 1).transform(progress);
    final double opacity = (1 - progress).clamp(0.0, 1.0);
    for (final _ZapSpark spark in sparks) {
      final double dx = math.cos(spark.angle) * spark.distance * eased;
      final double dy = math.sin(spark.angle) * spark.distance * eased;
      final Paint paint = Paint()
        ..color = palette[spark.colorIndex].withValues(alpha: opacity)
        ..style = PaintingStyle.fill;
      canvas.drawCircle(
        center + Offset(dx, dy),
        spark.size * (1 - progress * 0.45),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ZapBurstPainter oldDelegate) =>
      oldDelegate.progress != progress;
}

class _RecentUnmatchedZapLeg {
  _RecentUnmatchedZapLeg({
    required this.selectedAddress,
    required this.blockHash,
    required this.senderAddress,
    required this.tokenStandard,
    required this.referenceTsMs,
    required this.displayedAtMs,
  });

  final String selectedAddress;
  final String blockHash;
  final String senderAddress;
  final TokenStandard tokenStandard;
  int referenceTsMs;
  final int displayedAtMs;
}

class _LiveZapModalState {
  _LiveZapModalState({
    required this.selectedAddress,
    required this.senderAddress,
    required this.referenceTsMs,
    required Iterable<String> blockHashes,
    required List<AccountBlock> pairedInfos,
    required String initialAmountDisplay,
    required String initialMessage,
  }) : blockHashes = Set<String>.of(blockHashes),
       pairedInfos = List<AccountBlock>.of(pairedInfos),
       tokenStandards = pairedInfos
           .map((AccountBlock info) => info.tokenStandard)
           .toSet(),
       latestMessage = initialMessage,
       amountNotifier = ValueNotifier<String>(initialAmountDisplay),
       messageNotifier = ValueNotifier<String>(initialMessage);

  final String selectedAddress;
  final String senderAddress;
  int referenceTsMs;
  final Set<String> blockHashes;
  final List<AccountBlock> pairedInfos;
  final Set<TokenStandard> tokenStandards;
  String latestMessage;
  bool attachedToDialog = false;
  bool absorptionScheduled = false;
  bool _disposed = false;
  final ValueNotifier<String> amountNotifier;
  final ValueNotifier<String> messageNotifier;

  bool get isDisposed => _disposed;

  void updateDisplay({required String amount, required String message}) {
    if (_disposed) {
      return;
    }
    amountNotifier.value = amount;
    messageNotifier.value = message;
  }

  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    amountNotifier.dispose();
    messageNotifier.dispose();
  }
}

class _ZapModalBody extends StatefulWidget {
  const _ZapModalBody({
    required this.fromAddress,
    required this.senderLabel,
    required this.initialAmountDisplay,
    required this.initialMessage,
    this.liveState,
  });

  final String fromAddress;
  final String? senderLabel;
  final String initialAmountDisplay;
  final String initialMessage;
  final _LiveZapModalState? liveState;

  @override
  State<_ZapModalBody> createState() => _ZapModalBodyState();
}

class _ZapModalBodyState extends State<_ZapModalBody> {
  @override
  void initState() {
    super.initState();
    final _LiveZapModalState? liveState = widget.liveState;
    if (liveState != null) {
      liveState.attachedToDialog = true;
      liveState.amountNotifier.addListener(_onLiveChange);
      liveState.messageNotifier.addListener(_onLiveChange);
    }
  }

  @override
  void dispose() {
    final _LiveZapModalState? liveState = widget.liveState;
    if (liveState != null) {
      liveState.amountNotifier.removeListener(_onLiveChange);
      liveState.messageNotifier.removeListener(_onLiveChange);
      liveState.dispose();
    }
    super.dispose();
  }

  void _onLiveChange() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final _LiveZapModalState? liveState = widget.liveState;
    final String amountDisplay =
        liveState?.amountNotifier.value ?? widget.initialAmountDisplay;
    final String message =
        liveState?.messageNotifier.value ?? widget.initialMessage;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        SyriusKeyValueRow(
          label: context.l10n.from,
          value: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              if (widget.senderLabel != null)
                Text(
                  widget.senderLabel!,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: tokens.textPrimary,
                  ),
                )
              else
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: SyriusStatusBadge(
                    label: context.l10n.unknownAddress,
                    tone: SyriusBadgeTone.warning,
                  ),
                ),
              SelectableText(
                widget.fromAddress,
                style: tokens.monoStyle(
                  fontSize: 12.5,
                  color: widget.senderLabel != null
                      ? tokens.textSecondary
                      : tokens.textPrimary,
                ),
              ),
            ],
          ),
        ),
        SyriusKeyValueRow(
          label: context.l10n.amount,
          value: Text(
            amountDisplay,
            style: tokens.monoStyle(
              fontWeight: FontWeight.w600,
              color: tokens.textPrimary,
            ),
          ),
        ),
        if (message.isNotEmpty) ...<Widget>[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: tokens.surfaceElevated,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: tokens.border),
            ),
            child: Text(
              message,
              style: TextStyle(
                fontSize: 15,
                height: 1.45,
                color: tokens.textPrimary,
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              Icon(Icons.info_outline, size: 14, color: tokens.textMuted),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  context.l10n.writtenBySenderNotSyrius,
                  style: TextStyle(fontSize: 12, color: tokens.textMuted),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

class _ActivityMeta {
  const _ActivityMeta({
    required this.label,
    required this.icon,
    required this.color,
    this.tintLabel = false,
    this.subtitle,
  });

  final String label;
  final IconData icon;
  final Color color;
  final bool tintLabel;
  final String? subtitle;
}

class _IconMicroButton extends StatelessWidget {
  const _IconMicroButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.color,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Icon(
            icon,
            size: 14,
            color: color ?? context.syriusTheme.textMuted,
          ),
        ),
      ),
    );
  }
}
