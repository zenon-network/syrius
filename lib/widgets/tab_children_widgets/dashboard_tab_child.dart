import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import 'package:lottie/lottie.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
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
  static const int _kDecodeCacheMaxEntries = 512;

  static final Expando<String> _hashHexCache = Expando<String>('dashHashHex');
  static final Expando<String> _addressStrCache = Expando<String>(
    'dashAddrStr',
  );
  static final String _kEmptyHashHex = emptyHash.toString();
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

  final ValueNotifier<bool> _allAddressesFilterNotifier = ValueNotifier<bool>(
    false,
  );
  final ValueNotifier<int> _risingVersion = ValueNotifier<int>(0);
  Timer? _risingResetTimer;
  String? _lastRewardsAddress;

  // Bounded LRU caches for Zap and ABI decoding keyed by AccountBlock.hash so
  // scrolling and row rebuilds skip re-hashing ABI signatures and UTF-8 decode.
  final _LruCache<String, ZapDecodeResult?> _zapDecodeCache =
      _LruCache<String, ZapDecodeResult?>(_kDecodeCacheMaxEntries);
  final _LruCache<String, ZapDecodeResult?> _zapStrictDecodeCache =
      _LruCache<String, ZapDecodeResult?>(_kDecodeCacheMaxEntries);
  final _LruCache<(String, String), BlockData?> _abiDecodeCache =
      _LruCache<(String, String), BlockData?>(_kDecodeCacheMaxEntries);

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

  static String _hashToHex(Hash hash) =>
      _hashHexCache[hash] ??= hash.toString();

  static String _addressToString(Address address) =>
      _addressStrCache[address] ??= address.toString();

  ZapDecodeResult? _decodeZapCached(
    AccountBlock info, {
    bool allowLegacyUtf8 = true,
  }) {
    if (info.data.isEmpty) {
      return null;
    }
    final String hashHex = _hashToHex(info.hash);
    if (hashHex == _kEmptyHashHex) {
      return ZapMessageCodec.decode(
        info.data,
        allowLegacyUtf8: allowLegacyUtf8,
      );
    }
    final _LruCache<String, ZapDecodeResult?> cache = allowLegacyUtf8
        ? _zapDecodeCache
        : _zapStrictDecodeCache;
    return cache.getOrPut(
      hashHex,
      () => ZapMessageCodec.decode(info.data, allowLegacyUtf8: allowLegacyUtf8),
    );
  }

  BlockData? _tryDecodeAbiCached(AccountBlock info, String abiKey, Abi abi) {
    if (info.data.isEmpty) {
      return null;
    }
    final String hashHex = _hashToHex(info.hash);
    if (hashHex == _kEmptyHashHex) {
      return _tryDecodeAbi(abi, info.data);
    }
    return _abiDecodeCache.getOrPut((
      hashHex,
      abiKey,
    ), () => _tryDecodeAbi(abi, info.data));
  }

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
    _risingResetTimer?.cancel();
    _allAddressesFilterNotifier.dispose();
    _risingVersion.dispose();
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

  ValueListenable<bool> _allAddressesFilterListenable(BuildContext context) {
    final ShellNavigationController? nav =
        _tryReadProvider<ShellNavigationController>(context);
    return nav?.dashboardAllAddressesFilter ?? _allAddressesFilterNotifier;
  }

  bool _isAllAddressesFilter(BuildContext context) {
    return _allAddressesFilterListenable(context).value;
  }

  void _setAllAddressesFilter(BuildContext context, bool value) {
    final ShellNavigationController? nav =
        _tryReadProvider<ShellNavigationController>(context);
    if (nav != null) {
      nav.dashboardAllAddressesFilter.value = value;
    }
    _allAddressesFilterNotifier.value = value;
  }

  Address? _activityQueryAddress([BuildContext? context]) {
    final bool allAddresses = context != null
        ? _isAllAddressesFilter(context)
        : _allAddressesFilterNotifier.value;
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
          .map((AccountBlock b) => _hashToHex(b.hash))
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
              _risingActivityHashes.clear();
              _risingVersion.value += 1;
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
              info.token?.symbol ?? (isQsr ? kQsrCoin.symbol : kZnnCoin.symbol);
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
      if (!_isWithinZapPairingWindow(candidateTsMs, otherTsMs, nowMs: nowMs)) {
        continue;
      }
      final ZapDecodeResult? otherDecoded = _decodeZapCached(
        otherInfo,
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
      final ZapDecodeResult? decoded = _decodeZapCached(
        info,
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
        if (isReceive && _addressToString(info.toAddress) == selected) {
          final ZapDecodeResult? decoded = _decodeZapCached(
            info,
            allowLegacyUtf8: false,
          );
          if (decoded != null && decoded.hasMagicPrefix) {
            baselineHashes.add(_hashToHex(block.hash));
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
      final ZapDecodeResult? decoded = _decodeZapCached(
        info,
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
        final ZapDecodeResult? otherDecoded = _decodeZapCached(
          otherInfo,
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
      final ZapDecodeResult? decoded = _decodeZapCached(
        info,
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
    if (_lastRewardsAddress == null && parsed != null) {
      _lastRewardsAddress = selectedAddress;
    }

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
      child: _DashboardRewardsAddressSync(
        onSelectedAddressChanged: _handleExternalRewardsAddressChange,
        child: Builder(builder: _buildContent),
      ),
    );
  }

  void _handleExternalRewardsAddressChange(
    BuildContext innerContext,
    String selectedAddress,
  ) {
    if (selectedAddress == _lastRewardsAddress) {
      return;
    }
    final bool shouldRefresh = _lastRewardsAddress != null;
    _lastRewardsAddress = selectedAddress;
    if (!shouldRefresh) {
      return;
    }
    final Address parsed = Address.parse(selectedAddress);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !innerContext.mounted) {
        return;
      }
      if (kSelectedAddress != selectedAddress) {
        return;
      }
      innerContext.read<UncollectedPillarRewardsBloc>().add(
        FetchRequestData(address: parsed),
      );
      innerContext.read<UncollectedSentinelRewardsBloc>().add(
        FetchRequestData(address: parsed),
      );
      innerContext.read<UncollectedStakingRewardsBloc>().add(
        FetchRequestData(address: parsed),
      );
    });
  }

  Widget _buildContent(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _buildHeroBanner(context),
        const SizedBox(height: 12),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Expanded(flex: 16, child: _buildActivityCard(context)),
              const SizedBox(width: 12),
              Expanded(flex: 10, child: _buildRightSidebar(context)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildHeroBanner(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return SyriusHeroBanner(
      child: Row(
        children: <Widget>[
          Expanded(
            child: _SelectedAddressBuilder(
              builder: (BuildContext context, String selected) {
                return _buildHeroBalanceColumn(context, tokens, selected);
              },
            ),
          ),
          const SizedBox(width: 24),
          SizedBox(
            width: 220,
            child: _SelectedAddressBuilder(
              builder: (BuildContext context, String selected) {
                return _buildPlasmaSummary(context, tokens, selected);
              },
            ),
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
                onPressed: () => _openTransfer(context, TransferMode.receive),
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
      ),
    );
  }

  Widget _buildHeroBalanceColumn(
    BuildContext context,
    SyriusThemeTokens tokens,
    String selected,
  ) {
    final String addressLabel = selected.isNotEmpty
        ? ZenonAddressUtils.getLabel(selected)
        : context.l10n.addressNumber(1);
    final String shortAddr = _shorten(selected);

    return Selector<AppUiPreferencesNotifier, (bool, bool)>(
      selector: (_, AppUiPreferencesNotifier prefs) =>
          (prefs.hideBalances, prefs.showFiatValues),
      builder: (BuildContext context, (bool, bool) uiSlice, _) {
        final bool hideBalances = uiSlice.$1;
        final bool showFiatValues = uiSlice.$2;

        return BlocBuilder<MultipleBalanceBloc, MultipleBalanceState>(
          buildWhen: (MultipleBalanceState prev, MultipleBalanceState curr) {
            final AccountInfo? p = prev.data?[selected];
            final AccountInfo? c = curr.data?[selected];
            if (identical(p, c)) {
              return false;
            }
            return (p == null) != (c == null) ||
                p?.znn() != c?.znn() ||
                p?.qsr() != c?.qsr();
          },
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
              hidden: hideBalances,
            );
            final String qsrFormatted = _formatBalance(
              qsrRaw,
              kQsrCoin.decimals,
              hidden: hideBalances,
            );

            Widget buildBalancesWithFiat(FiatPriceService? fiatService) {
              final String? znnUsdText = !hideBalances && showFiatValues
                  ? fiatService?.formatTokenUsd(
                      tokenStandard: kZnnCoin.tokenStandard,
                      rawAmount: znnRaw,
                      decimals: kZnnCoin.decimals,
                    )
                  : null;
              final String? qsrUsdText = !hideBalances && showFiatValues
                  ? fiatService?.formatTokenUsd(
                      tokenStandard: kQsrCoin.tokenStandard,
                      rawAmount: qsrRaw,
                      decimals: kQsrCoin.decimals,
                    )
                  : null;
              final double? totalUsd = showFiatValues
                  ? fiatService?.totalDualCoinUsd(
                      znnRaw: znnRaw,
                      qsrRaw: qsrRaw,
                    )
                  : null;
              final String? totalUsdText = !showFiatValues || totalUsd == null
                  ? null
                  : hideBalances
                  ? '≈ ••••'
                  : FiatPriceService.formatUsd(totalUsd, approximate: true);

              return Column(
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
                      _CopyAddressMicroButton(address: selected),
                      _buildAddressSwitcher(context, tokens),
                      if (!hideBalances) ...<Widget>[
                        const SizedBox(width: 4),
                        _IconMicroButton(
                          icon: Icons.visibility_outlined,
                          color: tokens.textMuted,
                          tooltip: context.l10n.hideBalances,
                          onTap: () => context
                              .read<AppUiPreferencesNotifier>()
                              .toggleHideBalances(),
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
                                letterSpacing: hideBalances ? 2.4 : -0.68,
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
                        if (hideBalances) ...<Widget>[
                          const SizedBox(width: 12),
                          _HiddenBalanceEye(
                            tooltip: context.l10n.hideBalances,
                            onReveal: () => context
                                .read<AppUiPreferencesNotifier>()
                                .toggleHideBalances(),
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
                            letterSpacing: hideBalances ? 1.4 : null,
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
              );
            }

            if (!showFiatValues) {
              return buildBalancesWithFiat(null);
            }
            return _OptionalFiatPriceSelector(
              builder: (BuildContext context, FiatPriceService? fiat) =>
                  buildBalancesWithFiat(fiat),
            );
          },
        );
      },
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

  static PlasmaInfoWrapper? _findPlasmaEntry(
    List<PlasmaInfoWrapper>? entries,
    String selectedAddress,
  ) {
    if (entries == null || entries.isEmpty) {
      return null;
    }
    for (final PlasmaInfoWrapper item in entries) {
      if (item.address == selectedAddress) {
        return item;
      }
    }
    return entries.first;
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
      buildWhen:
          (
            InfiniteListState<PlasmaInfoWrapper> prev,
            InfiniteListState<PlasmaInfoWrapper> curr,
          ) {
            final PlasmaInfoWrapper? p = _findPlasmaEntry(
              prev.data,
              selectedAddress,
            );
            final PlasmaInfoWrapper? c = _findPlasmaEntry(
              curr.data,
              selectedAddress,
            );
            return p?.plasmaInfo.currentPlasma != c?.plasmaInfo.currentPlasma ||
                p?.plasmaInfo.maxPlasma != c?.plasmaInfo.maxPlasma;
          },
      builder:
          (BuildContext context, InfiniteListState<PlasmaInfoWrapper> state) {
            final PlasmaInfoWrapper? match = _findPlasmaEntry(
              state.data,
              selectedAddress,
            );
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

  Widget _buildActivityCard(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;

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
                _SelectedAddressBuilder(
                  builder: (BuildContext context, String selectedAddr) {
                    return ValueListenableBuilder<bool>(
                      valueListenable: _allAddressesFilterListenable(context),
                      builder: (BuildContext context, bool isAll, _) {
                        final List<String> addresses = kDefaultAddressList
                            .whereType<String>()
                            .toList();
                        final List<SyriusPopupMenuOption<String>>
                        filterOptions = <SyriusPopupMenuOption<String>>[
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
                              selected: !isAll && addr == selectedAddr,
                            ),
                        ];
                        return SyriusPopupMenuButton<String>(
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
                                          selectedAddr,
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
                        );
                      },
                    );
                  },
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
                  buildWhen:
                      (
                        InfiniteListState<AccountBlock> prev,
                        InfiniteListState<AccountBlock> curr,
                      ) =>
                          !identical(prev.data, curr.data) ||
                          prev.status != curr.status ||
                          prev.hasReachedMax != curr.hasReachedMax ||
                          prev.error != curr.error,
                  listener:
                      (
                        BuildContext context,
                        InfiniteListState<AccountBlock> state,
                      ) {
                        if (state.status == InfiniteListStatus.success) {
                          _handleActivitySnapshot(
                            context,
                            context.read<AppUiPreferencesNotifier>(),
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
                        final AppUiPreferencesNotifier uiPrefs = context
                            .read<AppUiPreferencesNotifier>();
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
                          InfiniteListStatus.success =>
                            Selector<
                              AppUiPreferencesNotifier,
                              (bool, Map<String, String>)
                            >(
                              selector: (_, AppUiPreferencesNotifier prefs) =>
                                  (prefs.hideBalances, prefs.contacts),
                              shouldRebuild:
                                  (
                                    (bool, Map<String, String>) prev,
                                    (bool, Map<String, String>) next,
                                  ) =>
                                      prev.$1 != next.$1 ||
                                      !mapEquals(prev.$2, next.$2),
                              builder:
                                  (
                                    BuildContext context,
                                    (bool, Map<String, String>) slice,
                                    _,
                                  ) => ValueListenableBuilder<int>(
                                    valueListenable: _risingVersion,
                                    builder: (BuildContext context, _, _) =>
                                        _buildActivityList(
                                          context,
                                          tokens,
                                          hideBalances: slice.$1,
                                          contacts: slice.$2,
                                          loaded,
                                          hasReachedMax: state.hasReachedMax,
                                          hasLoadMoreError:
                                              state.status ==
                                              InfiniteListStatus.failure,
                                        ),
                                  ),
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
    List<AccountBlock> blocks, {
    required bool hideBalances,
    required Map<String, String> contacts,
    required bool hasReachedMax,
    bool hasLoadMoreError = false,
  }) {
    final AppLocalizations l10n = context.l10n;
    if (blocks.isEmpty) {
      return SyriusEmptyState(message: l10n.noneYet);
    }
    final int nowMs = DateTime.now().millisecondsSinceEpoch;
    final _ActivityRowStyles rowStyles = _ActivityRowStyles(tokens);
    final Widget rowDivider = SizedBox(
      height: 1,
      child: ColoredBox(color: tokens.border),
    );

    return SyriusPaginatedListView(
      itemCount: blocks.length,
      hasReachedMax: hasReachedMax,
      hasLoadMoreError: hasLoadMoreError,
      isLoadingMore: context
          .read<LatestTransactionsBloc>()
          .isLoadingMoreListenable,
      dataIdentity: blocks,
      separatorBuilder: (_, _) => rowDivider,
      onLoadMore: () {
        if (_isAllAddressesFilter(context) || kSelectedAddress != null) {
          context.read<LatestTransactionsBloc>().add(
            InfiniteListMoreRequested(address: _activityQueryAddress(context)),
          );
        }
      },
      itemBuilder: (BuildContext context, int index) {
        final AccountBlock block = blocks[index];
        final bool isRising =
            _risingActivityHashes.isNotEmpty &&
            _risingActivityHashes.contains(_hashToHex(block.hash));
        final Widget row = _buildActivityRow(
          context,
          tokens,
          l10n,
          rowStyles,
          block,
          hideBalances: hideBalances,
          contacts: contacts,
          nowMs: nowMs,
        );
        if (!isRising) {
          return row;
        }
        return _RisingActivityRow(
          key: ValueKey<String>('rise_${_hashToHex(block.hash)}'),
          highlightColor: tokens.znnBrand,
          child: row,
        );
      },
    );
  }

  Widget _buildActivityRow(
    BuildContext context,
    SyriusThemeTokens tokens,
    AppLocalizations l10n,
    _ActivityRowStyles styles,
    AccountBlock txBlock, {
    required bool hideBalances,
    required Map<String, String> contacts,
    required int nowMs,
  }) {
    final bool isReceive = BlockUtils.isReceiveBlock(txBlock.blockType);
    final AccountBlock info = (isReceive && txBlock.pairedAccountBlock != null)
        ? txBlock.pairedAccountBlock!
        : txBlock;

    final ZapDecodeResult? zapDecoded = _decodeZapCached(info);
    final _ActivityMeta meta = _classifyActivity(
      l10n,
      tokens,
      info: info,
      isReceive: isReceive,
      isZap: zapDecoded != null,
    );

    final Address counterparty = isReceive ? info.address : info.toAddress;
    final String cpString = _addressToString(counterparty);
    final String? contactLabel = meta.subtitle != null
        ? null
        : (contacts[cpString] ??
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
    final String amountText = hideBalances
        ? '•••• $symbol'
        : '$sign${_formatRawAmount(info.amount, decimals)} $symbol';

    final int tsMs = _zapPairTimestampMs(txBlock, info);
    final String timeAgo = tsMs > 0
        ? _formatRelativeTime(l10n, tsMs, nowMs: nowMs)
        : l10n.pending;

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
                    style: meta.tintLabel
                        ? styles.labelTinted
                        : styles.labelSecondary,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: contactLabel != null
                ? Row(
                    children: <Widget>[
                      Text(contactLabel, style: styles.contactPrimary),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          meta.subtitle ?? _shorten(cpString),
                          overflow: TextOverflow.ellipsis,
                          style: styles.monoMuted,
                        ),
                      ),
                    ],
                  )
                : Text(
                    meta.subtitle ?? _shorten(cpString),
                    overflow: TextOverflow.ellipsis,
                    style: styles.monoSecondary,
                  ),
          ),
          const SizedBox(width: 12),
          Text(
            amountText,
            style: hideBalances || info.amount == BigInt.zero
                ? styles.amountSecondary
                : styles.amountPrimary,
          ),
          SizedBox(
            width: 68,
            child: Text(
              timeAgo,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
              style: styles.timeMuted,
            ),
          ),
          const SizedBox(width: 14),
          if (zapDecoded != null && zapDecoded.hasMessage)
            SyriusPillButton(
              label: l10n.message,
              compact: true,
              height: 26,
              onPressed: () => _showZapMessageModal(
                context,
                fromAddress: _addressToString(info.address),
                amountDisplay:
                    '${_formatRawAmount(info.amount, decimals)} $symbol',
                message: zapDecoded.message,
              ),
            )
          else
            MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  final String base = context
                      .read<AppUiPreferencesNotifier>()
                      .selectedExplorer;
                  unawaited(
                    NavigationUtils.openUrl(
                      '$base/transaction/${_hashToHex(info.hash)}',
                    ),
                  );
                },
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: styles.explorerIcon,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildRightSidebar(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        const _ToCollectCard(),
        const SizedBox(height: 12),
        _TokensAccordionCard(changePage: widget.changePage),
        const Expanded(child: _InFlightPendingSection()),
      ],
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
    // Update _lastRewardsAddress before notifying SelectedAddressNotifier and
    // dispatching the 3 reward fetches so external-change listeners do not
    // double-fire identical FetchRequestData RPCs.
    _lastRewardsAddress = newAddress;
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
    AppLocalizations l10n,
    SyriusThemeTokens tokens, {
    required AccountBlock info,
    required bool isReceive,
    required bool isZap,
  }) {
    if (isZap) {
      return _ActivityMeta(
        label: l10n.zap,
        icon: Icons.bolt_rounded,
        color: tokens.znnInk,
        tintLabel: true,
      );
    }

    final String target = _addressToString(info.toAddress);
    final String source = _addressToString(info.address);
    final bool mayBeContract =
        target.startsWith('z1qxemdedded') || source.startsWith('z1qxemdedded');

    if (mayBeContract) {
      if (target == _kPlasmaAddressStr || source == _kPlasmaAddressStr) {
        final BlockData? decoded = _tryDecodeAbiCached(
          info,
          'plasma',
          Definitions.plasma,
        );
        final Object? beneficiary = decoded?.params['address'];
        final String? benAddr = beneficiary?.toString();
        final String plasmaSub = benAddr != null && benAddr.isNotEmpty
            ? '${l10n.plasma}, ${ZenonAddressUtils.getLabel(benAddr)}'
            : l10n.plasma;
        return _ActivityMeta(
          label: decoded?.function == 'Cancel' ? l10n.plasma : l10n.fused,
          icon: Icons.bolt_outlined,
          color: tokens.textSecondary,
          subtitle: plasmaSub,
        );
      }

      if (target == _kStakeAddressStr || source == _kStakeAddressStr) {
        if (isReceive) {
          return _ActivityMeta(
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
        return _ActivityMeta(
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
          return _ActivityMeta(
            label: l10n.reward,
            icon: Icons.monetization_on_outlined,
            color: tokens.znnInk,
            tintLabel: true,
            subtitle: pillarName != null && pillarName.isNotEmpty
                ? '${l10n.delegation}, $pillarName'
                : l10n.delegation,
          );
        }
        final bool isDelegate =
            decoded == null ||
            decoded.function == 'Delegate' ||
            decoded.function == 'Undelegate';
        return _ActivityMeta(
          label: isDelegate ? l10n.delegated : l10n.pillar,
          icon: Icons.layers_outlined,
          color: tokens.textSecondary,
          subtitle: pillarName != null && pillarName.isNotEmpty
              ? pillarName
              : null,
        );
      }

      if (target == _kSentinelAddressStr || source == _kSentinelAddressStr) {
        if (isReceive) {
          return _ActivityMeta(
            label: l10n.reward,
            icon: Icons.monetization_on_outlined,
            color: tokens.znnInk,
            tintLabel: true,
            subtitle: l10n.sentinel,
          );
        }
        return _ActivityMeta(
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
        return _ActivityMeta(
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
        return _ActivityMeta(
          label: l10n.swap,
          icon: Icons.swap_horiz_rounded,
          color: isReceive ? tokens.znnInk : tokens.textSecondary,
          tintLabel: isReceive,
        );
      }

      if (target == _kAcceleratorAddressStr ||
          source == _kAcceleratorAddressStr) {
        return _ActivityMeta(
          label: l10n.accelerator,
          icon: Icons.rocket_launch_outlined,
          color: isReceive ? tokens.znnInk : tokens.textSecondary,
          tintLabel: isReceive,
          subtitle: l10n.accelerator,
        );
      }
    }

    if (isReceive) {
      return _ActivityMeta(
        label: l10n.received,
        icon: Icons.arrow_downward_rounded,
        color: tokens.znnInk,
        tintLabel: true,
      );
    }
    return _ActivityMeta(
      label: l10n.sent,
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

  static String _formatRelativeTime(
    AppLocalizations l10n,
    int? timestampMs, {
    int? nowMs,
  }) {
    if (timestampMs == null) {
      return '';
    }
    final int diffMs =
        (nowMs ?? DateTime.now().millisecondsSinceEpoch) - timestampMs;
    final int minutes = diffMs ~/ Duration.millisecondsPerMinute;
    if (minutes < 1) {
      return l10n.now;
    }
    final int hours = diffMs ~/ Duration.millisecondsPerHour;
    if (hours < 1) {
      return '$minutes min';
    }
    final int days = diffMs ~/ Duration.millisecondsPerDay;
    if (days < 1) {
      return '$hours h';
    }
    return l10n.daysShortCount(days);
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
    return RepaintBoundary(
      child: Tooltip(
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
                  'assets/lottie/ic_anim_eye.lottie',
                  controller: _controller,
                  width: 140,
                  height: 140,
                  fit: BoxFit.contain,
                  decoder: syriusDotLottieDecoder,
                  backgroundLoading: true,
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

class _ActivityRowStyles {
  _ActivityRowStyles(SyriusThemeTokens tokens)
    : labelTinted = TextStyle(
        fontSize: 13.5,
        fontWeight: FontWeight.w500,
        color: tokens.znnInk,
      ),
      labelSecondary = TextStyle(
        fontSize: 13.5,
        fontWeight: FontWeight.w500,
        color: tokens.textSecondary,
      ),
      contactPrimary = TextStyle(
        fontSize: 13.5,
        fontWeight: FontWeight.w500,
        color: tokens.textPrimary,
      ),
      monoMuted = tokens.monoStyle(color: tokens.textMuted),
      monoSecondary = tokens.monoStyle(color: tokens.textSecondary),
      amountPrimary = tokens.monoStyle(
        fontSize: 13.5,
        fontWeight: FontWeight.w500,
        color: tokens.textPrimary,
      ),
      amountSecondary = tokens.monoStyle(
        fontSize: 13.5,
        fontWeight: FontWeight.w500,
        color: tokens.textSecondary,
      ),
      timeMuted = tokens.monoStyle(fontSize: 12.5, color: tokens.textMuted),
      explorerIcon = Icon(
        Icons.open_in_new_rounded,
        size: 14,
        color: tokens.textMuted,
      );

  final TextStyle labelTinted;
  final TextStyle labelSecondary;
  final TextStyle contactPrimary;
  final TextStyle monoMuted;
  final TextStyle monoSecondary;
  final TextStyle amountPrimary;
  final TextStyle amountSecondary;
  final TextStyle timeMuted;
  final Widget explorerIcon;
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

T? _tryReadDashboardProvider<T>(BuildContext context) {
  try {
    return Provider.of<T>(context, listen: false);
  } on Object {
    return null;
  }
}

/// Bounded O(1) LRU cache backed by Dart's insertion-ordered [Map].
class _LruCache<K, V> {
  _LruCache(this.maxEntries);

  final int maxEntries;
  final Map<K, V> _entries = <K, V>{};

  V getOrPut(K key, V Function() compute) {
    if (_entries.containsKey(key)) {
      final V value = _entries.remove(key) as V;
      _entries[key] = value;
      return value;
    }
    final V value = compute();
    if (_entries.length >= maxEntries && _entries.isNotEmpty) {
      _entries.remove(_entries.keys.first);
    }
    _entries[key] = value;
    return value;
  }
}

/// Side-effect listener inside Dashboard's [MultiBlocProvider] that refreshes
/// the 3 rewards BLoCs when [SelectedAddressNotifier] changes externally
/// without triggering a root widget rebuild.
class _DashboardRewardsAddressSync extends StatefulWidget {
  const _DashboardRewardsAddressSync({
    required this.onSelectedAddressChanged,
    required this.child,
  });

  final void Function(BuildContext context, String newAddress)
  onSelectedAddressChanged;
  final Widget child;

  @override
  State<_DashboardRewardsAddressSync> createState() =>
      _DashboardRewardsAddressSyncState();
}

class _DashboardRewardsAddressSyncState
    extends State<_DashboardRewardsAddressSync> {
  SelectedAddressNotifier? _notifier;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final SelectedAddressNotifier? next =
        _tryReadDashboardProvider<SelectedAddressNotifier>(context);
    if (!identical(next, _notifier)) {
      _notifier?.removeListener(_handleAddressChanged);
      _notifier = next;
      _notifier?.addListener(_handleAddressChanged);
    }
  }

  void _handleAddressChanged() {
    if (!mounted) {
      return;
    }
    final String? selected = kSelectedAddress;
    if (selected != null && selected.isNotEmpty) {
      widget.onSelectedAddressChanged(context, selected);
    }
  }

  @override
  void dispose() {
    _notifier?.removeListener(_handleAddressChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Leaf builder that subscribes to [SelectedAddressNotifier] when provided and
/// passes the active address string to [builder].
class _SelectedAddressBuilder extends StatelessWidget {
  const _SelectedAddressBuilder({required this.builder});

  final Widget Function(BuildContext context, String selectedAddress) builder;

  @override
  Widget build(BuildContext context) {
    final SelectedAddressNotifier? notifier =
        _tryReadDashboardProvider<SelectedAddressNotifier>(context);
    if (notifier == null) {
      return builder(context, kSelectedAddress ?? '');
    }
    return ListenableBuilder(
      listenable: notifier,
      builder: (BuildContext context, _) =>
          builder(context, kSelectedAddress ?? ''),
    );
  }
}

/// Leaf selector for [FiatPriceService] that only rebuilds when ZNN or QSR
/// spot prices actually change, and gracefully handles absent providers.
class _OptionalFiatPriceSelector extends StatelessWidget {
  const _OptionalFiatPriceSelector({required this.builder});

  final Widget Function(BuildContext context, FiatPriceService? fiatService)
  builder;

  @override
  Widget build(BuildContext context) {
    final FiatPriceService? fiat = _tryReadDashboardProvider<FiatPriceService>(
      context,
    );
    if (fiat == null) {
      return builder(context, null);
    }
    return Selector<FiatPriceService, (double?, double?)>(
      selector: (_, FiatPriceService service) =>
          (service.znnUsd, service.qsrUsd),
      builder: (BuildContext context, _, _) =>
          builder(context, context.read<FiatPriceService>()),
    );
  }
}

/// Leaf copy-address micro button isolating copied feedback state from the
/// hero banner.
class _CopyAddressMicroButton extends StatefulWidget {
  const _CopyAddressMicroButton({required this.address});

  final String address;

  @override
  State<_CopyAddressMicroButton> createState() =>
      _CopyAddressMicroButtonState();
}

class _CopyAddressMicroButtonState extends State<_CopyAddressMicroButton> {
  bool _copied = false;
  Timer? _resetTimer;

  @override
  void dispose() {
    _resetTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return _IconMicroButton(
      icon: _copied ? Icons.check_rounded : Icons.copy_rounded,
      color: _copied ? tokens.znnInk : tokens.textMuted,
      tooltip: _copied
          ? context.l10n.copiedToClipboard
          : context.l10n.copyAddress,
      onTap: widget.address.isEmpty
          ? null
          : () {
              unawaited(Clipboard.setData(ClipboardData(text: widget.address)));
              _resetTimer?.cancel();
              setState(() => _copied = true);
              _resetTimer = Timer(const Duration(milliseconds: 1600), () {
                if (mounted) {
                  setState(() => _copied = false);
                }
              });
            },
    );
  }
}

/// Isolated right-sidebar card for uncollected Pillar/Sentinel/Staking rewards.
class _ToCollectCard extends StatefulWidget {
  const _ToCollectCard();

  @override
  State<_ToCollectCard> createState() => _ToCollectCardState();
}

class _ToCollectCardState extends State<_ToCollectCard> {
  bool _collectingAll = false;

  static (BigInt, BigInt, bool) _rewardAmountsFor(
    FetchState<UncollectedReward> state,
    Address? loadedAddress,
    String activeAddress,
    bool Function(UncollectedReward) canCollectPredicate,
  ) {
    if (activeAddress.isEmpty ||
        state is! FetchPopulated<UncollectedReward> ||
        loadedAddress == null ||
        _DashboardTabChildState._addressToString(loadedAddress) !=
            activeAddress) {
      return (BigInt.zero, BigInt.zero, false);
    }
    final UncollectedReward data = state.data;
    return (data.znnAmount, data.qsrAmount, canCollectPredicate(data));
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
    final InFlightTxTracker? tracker =
        _tryReadDashboardProvider<InFlightTxTracker>(context);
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

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final UncollectedPillarRewardsBloc pillarBloc = context
        .read<UncollectedPillarRewardsBloc>();
    final UncollectedSentinelRewardsBloc sentinelBloc = context
        .read<UncollectedSentinelRewardsBloc>();
    final UncollectedStakingRewardsBloc stakeBloc = context
        .read<UncollectedStakingRewardsBloc>();

    return _SelectedAddressBuilder(
      builder: (BuildContext context, String activeAddress) {
        return BlocSelector<
          UncollectedPillarRewardsBloc,
          FetchState<UncollectedReward>,
          (BigInt, BigInt, bool)
        >(
          bloc: pillarBloc,
          selector: (FetchState<UncollectedReward> state) => _rewardAmountsFor(
            state,
            pillarBloc.loadedAddress,
            activeAddress,
            canCollectPillarRewards,
          ),
          builder:
              (BuildContext context, (BigInt, BigInt, bool) pillarAmounts) {
                return BlocSelector<
                  UncollectedSentinelRewardsBloc,
                  FetchState<UncollectedReward>,
                  (BigInt, BigInt, bool)
                >(
                  bloc: sentinelBloc,
                  selector: (FetchState<UncollectedReward> state) =>
                      _rewardAmountsFor(
                        state,
                        sentinelBloc.loadedAddress,
                        activeAddress,
                        canCollectSentinelRewards,
                      ),
                  builder:
                      (
                        BuildContext context,
                        (BigInt, BigInt, bool) sentinelAmounts,
                      ) {
                        return BlocSelector<
                          UncollectedStakingRewardsBloc,
                          FetchState<UncollectedReward>,
                          (BigInt, BigInt, bool)
                        >(
                          bloc: stakeBloc,
                          selector: (FetchState<UncollectedReward> state) =>
                              _rewardAmountsFor(
                                state,
                                stakeBloc.loadedAddress,
                                activeAddress,
                                canCollectStakeRewards,
                              ),
                          builder:
                              (
                                BuildContext context,
                                (BigInt, BigInt, bool) stakeAmounts,
                              ) {
                                return _buildToCollectBody(
                                  context,
                                  tokens: tokens,
                                  activeAddress: activeAddress,
                                  pillarAmounts: pillarAmounts,
                                  sentinelAmounts: sentinelAmounts,
                                  stakeAmounts: stakeAmounts,
                                );
                              },
                        );
                      },
                );
              },
        );
      },
    );
  }

  Widget _buildToCollectBody(
    BuildContext context, {
    required SyriusThemeTokens tokens,
    required String activeAddress,
    required (BigInt, BigInt, bool) pillarAmounts,
    required (BigInt, BigInt, bool) sentinelAmounts,
    required (BigInt, BigInt, bool) stakeAmounts,
  }) {
    final BigInt totalZnn =
        pillarAmounts.$1 + sentinelAmounts.$1 + stakeAmounts.$1;
    final BigInt totalQsr =
        pillarAmounts.$2 + sentinelAmounts.$2 + stakeAmounts.$2;
    final bool hasPillar = pillarAmounts.$3;
    final bool hasSentinel = sentinelAmounts.$3;
    final bool hasStaking = stakeAmounts.$3;
    final bool hasAny = hasPillar || hasSentinel || hasStaking;

    return Selector<AppUiPreferencesNotifier, (bool, bool)>(
      selector: (_, AppUiPreferencesNotifier prefs) =>
          (prefs.hideBalances, prefs.showFiatValues),
      builder: (BuildContext context, (bool, bool) uiSlice, _) {
        final bool hideBalances = uiSlice.$1;
        final bool showFiatValues = uiSlice.$2;
        final String znnStr = hideBalances
            ? '••••'
            : _DashboardTabChildState._formatRawAmount(
                totalZnn,
                kZnnCoin.decimals,
              );
        final String qsrStr = hideBalances
            ? '••••'
            : _DashboardTabChildState._formatRawAmount(
                totalQsr,
                kQsrCoin.decimals,
              );

        Widget buildCard(FiatPriceService? fiatService) {
          final double? rewardsUsd = hasAny && !hideBalances && showFiatValues
              ? fiatService?.totalDualCoinUsd(
                  znnRaw: totalZnn,
                  qsrRaw: totalQsr,
                )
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
                  onPressed: hasAny && activeAddress.isNotEmpty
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

        if (!hasAny || hideBalances || !showFiatValues) {
          return buildCard(null);
        }
        return _OptionalFiatPriceSelector(
          builder: (BuildContext context, FiatPriceService? fiat) =>
              buildCard(fiat),
        );
      },
    );
  }
}

/// Isolated right-sidebar accordion for held ZTS tokens with lazy [ListView].
class _TokensAccordionCard extends StatefulWidget {
  const _TokensAccordionCard({required this.changePage});

  final void Function(Tabs)? changePage;

  @override
  State<_TokensAccordionCard> createState() => _TokensAccordionCardState();
}

class _TokensAccordionCardState extends State<_TokensAccordionCard> {
  static const double _kTokenRowApproxExtent = 44;
  bool _tokensExpanded = false;

  static List<BalanceInfoListItem> _heldZtsFor(AccountInfo? info) {
    final List<BalanceInfoListItem>? items = info?.balanceInfoList;
    if (items == null || items.isEmpty) {
      return const <BalanceInfoListItem>[];
    }
    return items
        .where(
          (BalanceInfoListItem item) =>
              item.token != null &&
              item.balance != null &&
              item.balance! > BigInt.zero &&
              item.token!.tokenStandard != kZnnCoin.tokenStandard &&
              item.token!.tokenStandard != kQsrCoin.tokenStandard,
        )
        .toList();
  }

  static bool _heldZtsEqual(AccountInfo? a, AccountInfo? b) {
    if (identical(a, b)) {
      return true;
    }
    final List<BalanceInfoListItem> listA = _heldZtsFor(a);
    final List<BalanceInfoListItem> listB = _heldZtsFor(b);
    if (listA.length != listB.length) {
      return false;
    }
    for (int i = 0; i < listA.length; i += 1) {
      if (listA[i].token!.tokenStandard != listB[i].token!.tokenStandard ||
          listA[i].balance != listB[i].balance) {
        return false;
      }
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return _SelectedAddressBuilder(
      builder: (BuildContext context, String selected) {
        return BlocBuilder<MultipleBalanceBloc, MultipleBalanceState>(
          buildWhen: (MultipleBalanceState prev, MultipleBalanceState curr) =>
              !_heldZtsEqual(prev.data?[selected], curr.data?[selected]),
          builder: (BuildContext context, MultipleBalanceState state) {
            final List<BalanceInfoListItem> heldZts = _heldZtsFor(
              state.data?[selected],
            );

            return SyriusCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  InkWell(
                    onTap: () =>
                        setState(() => _tokensExpanded = !_tokensExpanded),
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
                      Selector<AppUiPreferencesNotifier, bool>(
                        selector: (_, AppUiPreferencesNotifier prefs) =>
                            prefs.hideBalances,
                        builder: (BuildContext context, bool hideBalances, _) {
                          final double listHeight = math.min(
                            220,
                            heldZts.length * _kTokenRowApproxExtent + 12,
                          );
                          return SizedBox(
                            height: listHeight,
                            child: ListView.builder(
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              itemCount: heldZts.length,
                              itemBuilder: (BuildContext context, int index) {
                                final BalanceInfoListItem item = heldZts[index];
                                final Token token = item.token!;
                                final String amt = hideBalances
                                    ? '••••'
                                    : _DashboardTabChildState._formatRawAmount(
                                        item.balance!,
                                        token.decimals,
                                      );
                                return InkWell(
                                  onTap: () =>
                                      widget.changePage?.call(Tabs.tokens),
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
                                            color: hideBalances
                                                ? tokens.textSecondary
                                                : tokens.textPrimary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                          );
                        },
                      ),
                  ],
                ],
              ),
            );
          },
        );
      },
    );
  }
}

/// Isolated right-sidebar section watching [InFlightTxTracker] only for the
/// selected address.
class _InFlightPendingSection extends StatefulWidget {
  const _InFlightPendingSection();

  @override
  State<_InFlightPendingSection> createState() =>
      _InFlightPendingSectionState();
}

class _InFlightPendingSectionState extends State<_InFlightPendingSection> {
  bool _hadInFlightTx = false;
  bool _pendingExpanded = false;

  static bool _inFlightListsDiffer(List<InFlightTx> a, List<InFlightTx> b) {
    if (a.length != b.length) {
      return true;
    }
    for (int i = 0; i < a.length; i += 1) {
      if (a[i].id != b[i].id ||
          a[i].label != b[i].label ||
          a[i].status != b[i].status) {
        return true;
      }
    }
    return false;
  }

  Widget _buildCard(
    BuildContext context,
    List<InFlightTx> inFlight, {
    required bool expanded,
  }) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return SyriusCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: expanded ? MainAxisSize.max : MainAxisSize.min,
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
                    turns: expanded ? 0.25 : 0,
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
          if (expanded) ...<Widget>[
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

  @override
  Widget build(BuildContext context) {
    final InFlightTxTracker? tracker =
        _tryReadDashboardProvider<InFlightTxTracker>(context);
    if (tracker == null) {
      return const SizedBox.shrink();
    }
    return _SelectedAddressBuilder(
      builder: (BuildContext context, String selected) {
        return Selector<InFlightTxTracker, List<InFlightTx>>(
          selector: (_, InFlightTxTracker t) =>
              t.activeForAddress(selected.isEmpty ? null : selected),
          shouldRebuild: _inFlightListsDiffer,
          builder: (BuildContext context, List<InFlightTx> inFlight, _) {
            if (inFlight.isNotEmpty && !_hadInFlightTx) {
              _hadInFlightTx = true;
              _pendingExpanded = true;
            } else if (inFlight.isEmpty && _hadInFlightTx) {
              _hadInFlightTx = false;
              _pendingExpanded = false;
            }
            if (inFlight.isEmpty) {
              return const SizedBox.shrink();
            }
            return Padding(
              padding: const EdgeInsets.only(top: 12),
              child: _pendingExpanded
                  ? _buildCard(context, inFlight, expanded: true)
                  : Align(
                      alignment: Alignment.topCenter,
                      child: _buildCard(context, inFlight, expanded: false),
                    ),
            );
          },
        );
      },
    );
  }
}
