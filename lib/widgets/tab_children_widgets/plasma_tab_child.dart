import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/model/model.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Redesigned two-column Plasma tab with left glow gauge + collapsible
/// address breakdown, and right Fuse drawer + multi-select cancel table
/// (Screens 21–22).
class PlasmaTabChild extends StatefulWidget {
  /// Creates a [PlasmaTabChild].
  const PlasmaTabChild({
    @visibleForTesting this.cancelPlasmaBlocBuilder,
    super.key,
  });

  /// Optional test hook to override [CancelPlasmaBloc] creation.
  @visibleForTesting
  final CancelPlasmaBloc Function()? cancelPlasmaBlocBuilder;

  @override
  State<PlasmaTabChild> createState() => _PlasmaTabChildState();
}

class _PlasmaTabChildState extends State<PlasmaTabChild> {
  static final NumberFormat _intFormat = NumberFormat.decimalPattern();
  static final NumberFormat _amountFormat = NumberFormat('#,##0.####');

  bool _showFuseDrawer = false;
  bool _otherAddressesExpanded = false;
  bool _editingCustomBeneficiary = false;
  final TextEditingController _amountController = TextEditingController();
  final TextEditingController _beneficiaryController = TextEditingController();
  final Set<Hash> _selectedFusionIds = <Hash>{};
  final Set<Hash> _collapsingFusionIds = <Hash>{};
  bool _fusing = false;
  bool _batchCancelling = false;
  StreamSubscription<CancelPlasmaState>? _batchCancelSub;
  Completer<CancelPlasmaState?>? _batchCancelCompleter;
  Timer? _unlockRefreshTimer;
  int? _scheduledUnlockHeight;
  String? _lastSelectedAddress;

  @override
  void initState() {
    super.initState();
    _lastSelectedAddress = kSelectedAddress;
    _beneficiaryController.text = kSelectedAddress ?? '';
  }

  @override
  void dispose() {
    _unlockRefreshTimer?.cancel();
    unawaited(_batchCancelSub?.cancel());
    _batchCancelSub = null;
    final Completer<CancelPlasmaState?>? completer = _batchCancelCompleter;
    _batchCancelCompleter = null;
    if (completer != null && !completer.isCompleted) {
      completer.complete(null);
    }
    _amountController.dispose();
    _beneficiaryController.dispose();
    super.dispose();
  }

  void _scheduleNextUnlockRefresh(
    BuildContext context,
    List<FusionEntryWrapper> entries,
    int lastHeight,
  ) {
    int? earliestExpiration;
    for (final FusionEntryWrapper wrapper in entries) {
      if (!wrapper.isRevocable) {
        final int exp = wrapper.fusionEntry.expirationHeight;
        if (earliestExpiration == null || exp < earliestExpiration) {
          earliestExpiration = exp;
        }
      }
    }
    if (earliestExpiration == null) {
      _unlockRefreshTimer?.cancel();
      _unlockRefreshTimer = null;
      _scheduledUnlockHeight = null;
      return;
    }
    if (_scheduledUnlockHeight == earliestExpiration &&
        (_unlockRefreshTimer?.isActive ?? false)) {
      return;
    }
    _unlockRefreshTimer?.cancel();
    _scheduledUnlockHeight = earliestExpiration;
    final int countdownSec = computeFusionCountdownSeconds(
      lastMomentumHeight: lastHeight,
      expirationHeight: earliestExpiration,
    );
    final Duration delay = Duration(
      seconds: countdownSec + kIntervalBetweenMomentums.inSeconds,
    );
    final FusedPlasmaBloc fusedBloc = context.read<FusedPlasmaBloc>();
    _unlockRefreshTimer = Timer(delay, () {
      _scheduledUnlockHeight = null;
      if (!mounted) {
        return;
      }
      final String? addr = kSelectedAddress;
      if (addr != null) {
        fusedBloc.add(
          InfiniteListRefreshRequested(address: Address.parse(addr)),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final Address address = Address.parse(kSelectedAddress!);
    return MultiBlocProvider(
      providers: <SingleChildWidget>[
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
          create: (_) =>
              widget.cancelPlasmaBlocBuilder?.call() ??
              CancelPlasmaBloc(
                accountBlockUtils: AccountBlockUtils(),
                zenon: zenon!,
                zenonAddressUtils: ZenonAddressUtils(),
              ),
        ),
      ],
      child: Builder(builder: _buildView),
    );
  }

  Widget _buildView(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final AppUiPreferencesNotifier uiPrefs = context
        .watch<AppUiPreferencesNotifier>();

    return Consumer<SelectedAddressNotifier>(
      builder: (BuildContext context, _, _) {
        final String? currentAddr = kSelectedAddress;
        if (currentAddr != null && currentAddr != _lastSelectedAddress) {
          final String? prevAddr = _lastSelectedAddress;
          _lastSelectedAddress = currentAddr;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) {
              return;
            }
            setState(() {
              _selectedFusionIds.clear();
              _collapsingFusionIds.clear();
              if (!_editingCustomBeneficiary ||
                  _beneficiaryController.text == prevAddr) {
                _beneficiaryController.text = currentAddr;
                _editingCustomBeneficiary = false;
              }
            });
            context.read<FusedPlasmaBloc>().add(
              InfiniteListRefreshRequested(address: Address.parse(currentAddr)),
            );
          });
        }

        return MultiBlocListener(
          listeners: <SingleChildWidget>[
            BlocListener<FusePlasmaBloc, FusePlasmaState>(
              listener: (BuildContext context, FusePlasmaState state) {
                if (state is FusePlasmaDone) {
                  setState(() {
                    _fusing = false;
                    _amountController.clear();
                    _showFuseDrawer = false;
                  });
                  _refreshAll(context);
                } else if (state is FusePlasmaFailure) {
                  setState(() => _fusing = false);
                  unawaited(
                    NotificationUtils.sendNotificationError(
                      state.exception,
                      context.l10n.plasmaFusingError,
                    ),
                  );
                }
              },
            ),
            BlocListener<CancelPlasmaBloc, CancelPlasmaState>(
              listener: (BuildContext context, CancelPlasmaState state) {
                if (!_batchCancelling &&
                    (state is CancelPlasmaDone ||
                        state is CancelPlasmaFailure)) {
                  _refreshAll(context);
                }
              },
            ),
          ],
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              SizedBox(
                width: 340,
                child: _buildLeftGaugePanel(context, tokens),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    _buildTopSummaryBar(context, tokens, uiPrefs),
                    AnimatedSize(
                      duration: const Duration(milliseconds: 320),
                      curve: Curves.easeOutCubic,
                      alignment: Alignment.topCenter,
                      child: _showFuseDrawer
                          ? Padding(
                              padding: const EdgeInsets.only(top: 12),
                              child: _buildFuseDrawer(context, tokens, uiPrefs),
                            )
                          : const SizedBox.shrink(),
                    ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: _buildFusedTableCard(context, tokens, uiPrefs),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildLeftGaugePanel(BuildContext context, SyriusThemeTokens tokens) {
    return Consumer<PlasmaGeneratedNotifier>(
      builder: (_, _, _) =>
          BlocBuilder<PlasmaStatsBloc, InfiniteListState<PlasmaInfoWrapper>>(
            builder:
                (
                  BuildContext context,
                  InfiniteListState<PlasmaInfoWrapper> state,
                ) {
                  final List<PlasmaInfoWrapper> entries =
                      state.data ?? const <PlasmaInfoWrapper>[];
                  PlasmaInfoWrapper? current;
                  for (final PlasmaInfoWrapper e in entries) {
                    if (e.address == kSelectedAddress) {
                      current = e;
                      break;
                    }
                  }
                  current ??= entries.isNotEmpty ? entries.first : null;
                  final int plasmaVal = current?.plasmaInfo.currentPlasma ?? 0;
                  final int maxPlasma = math.max(
                    current?.plasmaInfo.maxPlasma ?? 100000,
                    1,
                  );
                  final BigInt fusedQsr =
                      current?.plasmaInfo.qsrAmount ?? BigInt.zero;
                  final double progress = (plasmaVal / maxPlasma).clamp(
                    0.0,
                    1.0,
                  );
                  final int sendsEst = plasmaVal ~/ minPlasmaAmount.toInt();
                  final String level = _plasmaLevel(context, plasmaVal);

                  final List<PlasmaInfoWrapper> others = entries
                      .where(
                        (PlasmaInfoWrapper e) => e.address != kSelectedAddress,
                      )
                      .toList();
                  final int lowCount = others
                      .where(
                        (PlasmaInfoWrapper e) =>
                            _isLowPlasma(e.plasmaInfo.currentPlasma),
                      )
                      .length;

                  return SyriusCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Padding(
                          padding: const EdgeInsets.fromLTRB(22, 26, 22, 22),
                          child: Column(
                            children: <Widget>[
                              _BreathingPlasmaBolt(
                                pinkColor: tokens.ztsMagenta,
                                blueColor: tokens.qsrBlue,
                              ),
                              const SizedBox(height: 10),
                              Text(
                                _intFormat.format(plasmaVal),
                                style: tokens.monoStyle(
                                  fontSize: 30,
                                  fontWeight: FontWeight.w500,
                                  color: tokens.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${context.l10n.plasma.toUpperCase()} · $level',
                                style: tokens.microLabelStyle(),
                              ),
                              const SizedBox(height: 14),
                              BlocBuilder<
                                PowGeneratingStatusBloc,
                                PowGeneratingStatusState
                              >(
                                bloc: sl.isRegistered<PowGeneratingStatusBloc>()
                                    ? sl.get<PowGeneratingStatusBloc>()
                                    : null,
                                builder: (_, PowGeneratingStatusState pow) =>
                                    SyriusPlasmaBar(
                                      progress: progress,
                                      flowing: pow.isGenerating,
                                    ),
                              ),
                              if (!_otherAddressesExpanded) ...<Widget>[
                                const SizedBox(height: 10),
                                SizedBox(
                                  width: double.infinity,
                                  // Moves the estimate to its own line when
                                  // both texts do not fit side by side.
                                  child: Wrap(
                                    alignment: WrapAlignment.spaceBetween,
                                    spacing: 8,
                                    runSpacing: 4,
                                    children: <Widget>[
                                      Text.rich(
                                        TextSpan(
                                          children: <InlineSpan>[
                                            TextSpan(
                                              text: '${context.l10n.fused} ',
                                              style: TextStyle(
                                                fontSize: 13,
                                                color: tokens.textSecondary,
                                              ),
                                            ),
                                            TextSpan(
                                              text:
                                                  '${_formatRaw(
                                                    fusedQsr,
                                                    kQsrCoin.decimals,
                                                  )} QSR',
                                              style: tokens.monoStyle(
                                                color: tokens.textPrimary,
                                              ),
                                            ),
                                          ],
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      Text(
                                        context.l10n.enoughForAboutSends(
                                          sendsEst,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 13,
                                          color: tokens.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const Spacer(),
                        const SyriusDivider(),
                        InkWell(
                          onTap: () => setState(
                            () => _otherAddressesExpanded =
                                !_otherAddressesExpanded,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 18,
                              vertical: 14,
                            ),
                            child: Row(
                              children: <Widget>[
                                Text(
                                  context.l10n.otherAddresses,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                    color: tokens.textPrimary,
                                  ),
                                ),
                                const SizedBox(width: 7),
                                Text(
                                  '${others.length}',
                                  style: tokens.monoStyle(
                                    fontSize: 11.5,
                                    color: tokens.textMuted,
                                  ),
                                ),
                                const Spacer(),
                                if (!_otherAddressesExpanded && lowCount > 0)
                                  Text(
                                    '$lowCount low',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: tokens.textSecondary,
                                    ),
                                  ),
                                const SizedBox(width: 4),
                                Icon(
                                  _otherAddressesExpanded
                                      ? Icons.keyboard_arrow_down_rounded
                                      : Icons.chevron_right_rounded,
                                  size: 17,
                                  color: tokens.textMuted,
                                ),
                              ],
                            ),
                          ),
                        ),
                        AnimatedSize(
                          duration: const Duration(milliseconds: 240),
                          curve: Curves.easeOutCubic,
                          alignment: Alignment.topCenter,
                          child: _otherAddressesExpanded && others.isNotEmpty
                              ? Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    const SyriusDivider(),
                                    ConstrainedBox(
                                      constraints: const BoxConstraints(
                                        maxHeight: 200,
                                      ),
                                      child: ListView.builder(
                                        shrinkWrap: true,
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 18,
                                          vertical: 10,
                                        ),
                                        itemCount: others.length,
                                        itemBuilder: (_, int i) {
                                          final PlasmaInfoWrapper w = others[i];
                                          final double p =
                                              (w.plasmaInfo.currentPlasma /
                                                      math.max(
                                                        w.plasmaInfo.maxPlasma,
                                                        1,
                                                      ))
                                                  .clamp(0.0, 1.0);
                                          final String lvl = _plasmaLevel(
                                            context,
                                            w.plasmaInfo.currentPlasma,
                                          );
                                          final bool isLow = _isLowPlasma(
                                            w.plasmaInfo.currentPlasma,
                                          );
                                          return InkWell(
                                            borderRadius: BorderRadius.circular(
                                              6,
                                            ),
                                            onTap: () => setState(() {
                                              _beneficiaryController.text =
                                                  w.address;
                                              _editingCustomBeneficiary = false;
                                              _showFuseDrawer = true;
                                            }),
                                            child: Padding(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    vertical: 7,
                                                    horizontal: 2,
                                                  ),
                                              child: Row(
                                                children: <Widget>[
                                                  Expanded(
                                                    flex: 3,
                                                    child: Text(
                                                      ZenonAddressUtils
                                                          .getLabel(w.address),
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: TextStyle(
                                                        fontSize: 13,
                                                        color:
                                                            tokens.textPrimary,
                                                      ),
                                                    ),
                                                  ),
                                                  SizedBox(
                                                    width: 90,
                                                    child: SyriusPlasmaBar(
                                                      progress: p,
                                                      height: 5,
                                                    ),
                                                  ),
                                                  const SizedBox(width: 10),
                                                  SizedBox(
                                                    width: 48,
                                                    child: Text(
                                                      lvl,
                                                      textAlign:
                                                          TextAlign.right,
                                                      style: tokens
                                                          .microLabelStyle(
                                                            color: isLow
                                                                ? tokens.warning
                                                                : tokens
                                                                    .textMuted,
                                                          ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          );
                                        },
                                      ),
                                    ),
                                  ],
                                )
                              : const SizedBox.shrink(),
                        ),
                      ],
                    ),
                  );
                },
          ),
    );
  }

  Widget _buildTopSummaryBar(
    BuildContext context,
    SyriusThemeTokens tokens,
    AppUiPreferencesNotifier uiPrefs,
  ) {
    final MultipleBalanceState balState = context
        .watch<MultipleBalanceBloc>()
        .state;
    final BigInt availableQsr =
        balState.data?[kSelectedAddress]?.getBalance(kQsrCoin.tokenStandard) ??
        BigInt.zero;
    final FusedPlasmaBloc fusedBloc = context.watch<FusedPlasmaBloc>();
    final List<FusionEntryWrapper> entries =
        fusedBloc.state.data ?? const <FusionEntryWrapper>[];
    BigInt loadedFused = BigInt.zero;
    for (final FusionEntryWrapper e in entries) {
      loadedFused += e.fusionEntry.qsrAmount;
    }
    final BigInt totalFused = fusedBloc.totalFusedQsr ?? loadedFused;
    final int totalEntries = fusedBloc.totalEntryCount ?? entries.length;

    return SyriusCard(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      child: Row(
        children: <Widget>[
          SyriusMetricBlock(
            label: context.l10n.available,
            value: uiPrefs.hideBalances
                ? '••••'
                : _formatRaw(availableQsr, kQsrCoin.decimals),
            valueSuffix: kQsrCoin.symbol,
            suffixColor: tokens.qsrBlue,
          ),
          const SizedBox(width: 28),
          SyriusMetricBlock(
            label: context.l10n.fusedByYou,
            value: uiPrefs.hideBalances
                ? '••••'
                : _formatRaw(totalFused, kQsrCoin.decimals),
            valueSuffix: kQsrCoin.symbol,
            suffixColor: tokens.qsrBlue,
            secondaryText: _showFuseDrawer
                ? null
                : context.l10n.inEntriesCount(totalEntries),
          ),
          const Spacer(),
          if (_showFuseDrawer)
            SyriusPillButton(
              label: context.l10n.close,
              icon: Icons.close_rounded,
              height: 38,
              onPressed: () => setState(() => _showFuseDrawer = false),
            )
          else
            SyriusGradientButton(
              key: const Key('plasma_open_fuse_drawer_button'),
              label: context.l10n.fuse,
              icon: Icons.bolt_rounded,
              height: 38,
              onPressed: () => setState(() => _showFuseDrawer = true),
            ),
        ],
      ),
    );
  }

  Widget _buildFuseDrawer(
    BuildContext context,
    SyriusThemeTokens tokens,
    AppUiPreferencesNotifier uiPrefs,
  ) {
    final MultipleBalanceState balState = context
        .watch<MultipleBalanceBloc>()
        .state;
    final BigInt availableQsr =
        balState.data?[kSelectedAddress]?.getBalance(kQsrCoin.tokenStandard) ??
        BigInt.zero;
    final String amountText = _amountController.text.trim();
    final String beneficiary = _beneficiaryController.text.trim();
    final BigInt wholeMaxQsr = truncateToWholeQsr(availableQsr);

    final String? amountError = amountText.isNotEmpty
        ? (!isIntegerQsrAmount(amountText)
              ? context.l10n.enterWholeNumberAmount
              : InputValidators.correctValue(
                  amountText,
                  wholeMaxQsr,
                  kQsrCoin.decimals,
                  fuseMinQsrAmount,
                  canBeEqualToMin: true,
                  l10n: context.l10n,
                ))
        : null;
    final String? addrError = beneficiary.isNotEmpty
        ? InputValidators.checkAddress(beneficiary, l10n: context.l10n)
        : null;
    final bool valid =
        amountError == null &&
        addrError == null &&
        canFusePlasma(
          amountText: amountText,
          maxQsrBalance: availableQsr,
          beneficiaryAddress: beneficiary,
        );

    final String? knownLabel =
        uiPrefs.contactLabelFor(beneficiary) ??
        (kDefaultAddressList.contains(beneficiary)
            ? ZenonAddressUtils.getLabel(beneficiary)
            : null);
    final bool showFriendlyDisplay =
        !_editingCustomBeneficiary && knownLabel != null;

    return SyriusCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Expanded(
                flex: 4,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      context.l10n.amount.toUpperCase(),
                      style: tokens.microLabelStyle(),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      key: const Key('fuse_plasma_amount_field'),
                      controller: _amountController,
                      onChanged: (_) => setState(() {}),
                      inputFormatters: FormatUtils.getAmountTextInputFormatters(
                        _amountController.text,
                      ),
                      style: tokens.monoStyle(
                        fontSize: 16,
                        color: tokens.textPrimary,
                      ),
                      decoration: InputDecoration(
                        isDense: true,
                        filled: true,
                        fillColor: tokens.surfaceElevated,
                        hintText: '100',
                        errorText: amountError,
                        suffixIcon: Padding(
                          padding: const EdgeInsets.only(right: 10),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              InkWell(
                                borderRadius: BorderRadius.circular(4),
                                onTap: wholeMaxQsr > BigInt.zero
                                    ? () {
                                        final String? nextText =
                                            resolveMaxAmountTextFromInput(
                                              maxBalance: wholeMaxQsr,
                                              decimals: kQsrCoin.decimals,
                                              currentText:
                                                  isIntegerQsrAmount(amountText)
                                                  ? amountText
                                                  : '',
                                            );
                                        if (nextText != null) {
                                          setState(() {
                                            _amountController.text = nextText;
                                          });
                                        }
                                      }
                                    : null,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                    vertical: 2,
                                  ),
                                  child: Text(
                                    context.l10n.max,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                      color: tokens.znnGreen,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                'QSR',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: tokens.qsrBlue,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 5,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      context.l10n.forText.toUpperCase(),
                      style: tokens.microLabelStyle(),
                    ),
                    const SizedBox(height: 8),
                    if (showFriendlyDisplay)
                      _buildFriendlyBeneficiaryField(
                        context,
                        tokens,
                        uiPrefs,
                        label: knownLabel,
                        address: beneficiary,
                      )
                    else
                      TextField(
                        key: const Key('fuse_plasma_beneficiary_address_field'),
                        controller: _beneficiaryController,
                        onChanged: (_) => setState(() {}),
                        style: tokens.monoStyle(
                          color: tokens.textPrimary,
                        ),
                        decoration: InputDecoration(
                          isDense: true,
                          filled: true,
                          fillColor: tokens.surfaceElevated,
                          hintText: context.l10n.beneficiaryAddress,
                          errorText: addrError,
                          suffixIcon: _buildBeneficiaryPickerMenu(
                            context,
                            tokens,
                            uiPrefs,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              SyriusGradientButton(
                key: const Key('fuse_plasma_submit_button'),
                height: 42,
                isLoading: _fusing,
                label: amountText.isNotEmpty
                    ? '${context.l10n.fuse} $amountText QSR'
                    : context.l10n.fuse,
                onPressed: valid && !_fusing
                    ? () {
                        setState(() => _fusing = true);
                        context.read<FusePlasmaBloc>().add(
                          FusePlasmaRequested(
                            beneficiaryAddress: beneficiary,
                            amount: amountText.extractDecimals(
                              kQsrCoin.decimals,
                            ),
                          ),
                        );
                      }
                    : null,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            'Fused QSR can be taken back after 10 hours.',
            style: TextStyle(fontSize: 12.5, color: tokens.textMuted),
          ),
        ],
      ),
    );
  }

  Widget _buildFriendlyBeneficiaryField(
    BuildContext context,
    SyriusThemeTokens tokens,
    AppUiPreferencesNotifier uiPrefs, {
    required String label,
    required String address,
  }) {
    return Container(
      height: 42,
      padding: const EdgeInsets.only(left: 12, right: 4),
      decoration: BoxDecoration(
        color: tokens.surfaceElevated,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: tokens.border),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: InkWell(
              key: const Key('fuse_plasma_beneficiary_display'),
              onTap: () => setState(() => _editingCustomBeneficiary = true),
              child: Row(
                children: <Widget>[
                  Flexible(
                    child: Text(
                      label,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        color: tokens.textPrimary,
                      ),
                    ),
                  ),
                  if (address != kSelectedAddress) ...<Widget>[
                    const SizedBox(width: 8),
                    Text(
                      _shorten(address),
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
          _buildBeneficiaryPickerMenu(context, tokens, uiPrefs),
        ],
      ),
    );
  }

  Widget _buildBeneficiaryPickerMenu(
    BuildContext context,
    SyriusThemeTokens tokens,
    AppUiPreferencesNotifier uiPrefs,
  ) {
    const String customValue = '__custom__';
    final List<String> walletAddresses = kDefaultAddressList
        .whereType<String>()
        .toList();
    final List<MapEntry<String, String>> contacts = uiPrefs.contacts.entries
        .where((MapEntry<String, String> e) => !walletAddresses.contains(e.key))
        .toList();

    return PopupMenuButton<String>(
      color: tokens.surface,
      tooltip: context.l10n.anotherAddress,
      onSelected: (String value) {
        if (value == customValue) {
          setState(() {
            _editingCustomBeneficiary = true;
            _beneficiaryController.clear();
          });
          return;
        }
        setState(() {
          _beneficiaryController.text = value;
          _editingCustomBeneficiary = false;
        });
      },
      itemBuilder: (_) => <PopupMenuEntry<String>>[
        for (final String a in walletAddresses)
          PopupMenuItem<String>(
            value: a,
            child: Text(
              '${ZenonAddressUtils.getLabel(a)} (${_shorten(a)})',
              style: TextStyle(fontSize: 12.5, color: tokens.textPrimary),
            ),
          ),
        if (contacts.isNotEmpty) const PopupMenuDivider(),
        for (final MapEntry<String, String> c in contacts)
          PopupMenuItem<String>(
            value: c.key,
            child: Text(
              '${c.value} (${_shorten(c.key)})',
              style: TextStyle(fontSize: 12.5, color: tokens.textPrimary),
            ),
          ),
        const PopupMenuDivider(),
        PopupMenuItem<String>(
          value: customValue,
          child: Text(
            context.l10n.anotherAddress,
            style: TextStyle(fontSize: 12.5, color: tokens.znnGreen),
          ),
        ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              context.l10n.anotherAddress,
              style: TextStyle(fontSize: 12.5, color: tokens.textSecondary),
            ),
            Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 16,
              color: tokens.textMuted,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFusedTableCard(
    BuildContext context,
    SyriusThemeTokens tokens,
    AppUiPreferencesNotifier uiPrefs,
  ) {
    return BlocBuilder<FusedPlasmaBloc, InfiniteListState<FusionEntryWrapper>>(
      builder:
          (BuildContext context, InfiniteListState<FusionEntryWrapper> state) {
            final FusedPlasmaBloc fusedBloc = context.read<FusedPlasmaBloc>();
            final List<FusionEntryWrapper> entries =
                state.data ?? const <FusionEntryWrapper>[];
            final int totalCount = fusedBloc.totalEntryCount ?? entries.length;
            return SyriusCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 12, 14, 12),
                    child: Row(
                      children: <Widget>[
                        Text(
                          context.l10n.fused,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: tokens.textPrimary,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '$totalCount',
                          style: tokens.monoStyle(
                            fontSize: 11.5,
                            color: tokens.textMuted,
                          ),
                        ),
                        const Spacer(),
                        if (_selectedFusionIds.isNotEmpty) ...<Widget>[
                          Text(
                            '${_selectedFusionIds.length} '
                            '${context.l10n.selected}',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: tokens.textSecondary,
                            ),
                          ),
                          const SizedBox(width: 10),
                          SyriusPillButton(
                            label: context.l10n.cancelFusesCount(
                              _selectedFusionIds.length,
                            ),
                            compact: true,
                            isLoading: _batchCancelling,
                            onPressed: _batchCancelling
                                ? null
                                : () => unawaited(
                                    _cancelSelectedFusions(context),
                                  ),
                          ),
                        ] else
                          Text(
                            context.l10n.selectRowsToCancelTogether,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: tokens.textSecondary,
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SyriusDivider(),
                  Expanded(
                    child: switch (state.status) {
                      InfiniteListStatus.initial => const SyriusLoadingWidget(),
                      InfiniteListStatus.failure when entries.isEmpty =>
                        SyriusErrorWidget(state.error!),
                      InfiniteListStatus.failure ||
                      InfiniteListStatus.success =>
                        entries.isEmpty
                            ? SyriusEmptyState(message: context.l10n.noneYet)
                            : _buildEntriesTable(
                                context,
                                tokens,
                                uiPrefs,
                                entries,
                                hasReachedMax: state.hasReachedMax,
                                hasLoadMoreError:
                                    state.status == InfiniteListStatus.failure,
                              ),
                    },
                  ),
                ],
              ),
            );
          },
    );
  }

  Widget _buildEntriesTable(
    BuildContext context,
    SyriusThemeTokens tokens,
    AppUiPreferencesNotifier uiPrefs,
    List<FusionEntryWrapper> entries, {
    required bool hasReachedMax,
    bool hasLoadMoreError = false,
  }) {
    final int lastHeight =
        context.read<FusedPlasmaBloc>().lastMomentumHeight ?? 0;
    _scheduleNextUnlockRefresh(context, entries, lastHeight);

    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
          child: Row(
            children: <Widget>[
              const SizedBox(width: 34),
              Expanded(
                flex: 2,
                child: Text(
                  context.l10n.amount.toUpperCase(),
                  style: tokens.microLabelStyle(),
                ),
              ),
              Expanded(
                flex: 3,
                child: Text(
                  context.l10n.beneficiary.toUpperCase(),
                  style: tokens.microLabelStyle(),
                ),
              ),
              Expanded(
                flex: 3,
                child: Text(
                  context.l10n.expires.toUpperCase(),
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
            itemCount: entries.length,
            hasReachedMax: hasReachedMax,
            hasLoadMoreError: hasLoadMoreError,
            isLoadingMore: context
                .read<FusedPlasmaBloc>()
                .isLoadingMoreListenable,
            dataIdentity: entries,
            separatorBuilder: (_, _) => const SyriusDivider(),
            onLoadMore: () {
              final String? addr = kSelectedAddress;
              if (addr != null) {
                context.read<FusedPlasmaBloc>().add(
                  InfiniteListMoreRequested(address: Address.parse(addr)),
                );
              }
            },
            itemBuilder: (BuildContext context, int index) {
              final FusionEntryWrapper wrapper = entries[index];
              final FusionEntry entry = wrapper.fusionEntry;
              final bool revocable = wrapper.isRevocable;
              final bool selected = _selectedFusionIds.contains(entry.id);
              final bool collapsing = _collapsingFusionIds.contains(entry.id);
              final String beneStr = entry.beneficiary.toString();
              final bool isSelf = beneStr == kSelectedAddress;
              final String? contactName = uiPrefs.contactLabelFor(beneStr);
              final bool isOwnWallet = kDefaultAddressList.contains(beneStr);
              final String primaryBeneLabel =
                  contactName ??
                  (isOwnWallet
                      ? ZenonAddressUtils.getLabel(beneStr)
                      : _shorten(beneStr));
              final Duration remainingDur = Duration(
                seconds: computeFusionCountdownSeconds(
                  lastMomentumHeight: lastHeight,
                  expirationHeight: entry.expirationHeight,
                ),
              );

              return AnimatedSize(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                child: collapsing
                    ? const SizedBox.shrink()
                    : AnimatedContainer(
                        duration: const Duration(milliseconds: 140),
                        color: selected
                            ? tokens.surfaceElevated
                            : Colors.transparent,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 10,
                        ),
                        child: Row(
                          children: <Widget>[
                            SizedBox(
                              width: 34,
                              child: _buildRowCheckbox(
                                checkboxKey: Key(
                                  'plasma_fusion_checkbox_${entry.id}',
                                ),
                                tokens: tokens,
                                value: selected,
                                enabled: revocable && !_batchCancelling,
                                onChanged: (bool next) {
                                  setState(() {
                                    if (next) {
                                      _selectedFusionIds.add(entry.id);
                                    } else {
                                      _selectedFusionIds.remove(entry.id);
                                    }
                                  });
                                },
                              ),
                            ),
                            Expanded(
                              flex: 2,
                              child: Text(
                                uiPrefs.hideBalances
                                    ? '•••• QSR'
                                    : '${_formatRaw(
                                          entry.qsrAmount,
                                          kQsrCoin.decimals,
                                        )} QSR',
                                style: tokens.monoStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w500,
                                  color: tokens.textPrimary,
                                ),
                              ),
                            ),
                            Expanded(
                              flex: 3,
                              child: Row(
                                children: <Widget>[
                                  Flexible(
                                    child: Text(
                                      primaryBeneLabel,
                                      overflow: TextOverflow.ellipsis,
                                      style:
                                          contactName != null || !isOwnWallet
                                          ? tokens.monoStyle(
                                              color: tokens.textSecondary,
                                            )
                                          : TextStyle(
                                              fontSize: 13.5,
                                              color: tokens.textPrimary,
                                            ),
                                    ),
                                  ),
                                  if (contactName != null) ...<Widget>[
                                    const SizedBox(width: 6),
                                    Text(
                                      _shorten(beneStr),
                                      style: tokens.monoStyle(
                                        fontSize: 12,
                                        color: tokens.textMuted,
                                      ),
                                    ),
                                  ],
                                  if (isSelf) ...<Widget>[
                                    const SizedBox(width: 7),
                                    SyriusStatusBadge(
                                      label: context.l10n.thisText,
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            Expanded(
                              flex: 3,
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: revocable
                                    ? SyriusStatusBadge(
                                        label: context.l10n.cancelable,
                                        tone: SyriusBadgeTone.success,
                                        icon: Icons.check_rounded,
                                      )
                                    : SyriusStatusBadge(
                                        label: _formatDuration(remainingDur),
                                        tone: SyriusBadgeTone.info,
                                        icon: Icons.lock_outline_rounded,
                                      ),
                              ),
                            ),
                            SizedBox(
                              width: 112,
                              child: Align(
                                alignment: Alignment.centerRight,
                                child: revocable
                                    ? CancelPlasmaButton(
                                        plasmaHash: entry.id,
                                        onCancelled: () => _onSingleCancelled(
                                          context,
                                          entry.id,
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
                      ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildRowCheckbox({
    required SyriusThemeTokens tokens,
    required bool value,
    required bool enabled,
    required ValueChanged<bool> onChanged,
    Key? checkboxKey,
  }) {
    return Align(
      alignment: Alignment.centerLeft,
      child: InkWell(
        key: checkboxKey,
        onTap: enabled ? () => onChanged(!value) : null,
        borderRadius: BorderRadius.circular(4),
        mouseCursor: enabled
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        child: Opacity(
          opacity: enabled ? 1.0 : 0.35,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            width: 16,
            height: 16,
            decoration: BoxDecoration(
              color: value ? tokens.znnGreen : Colors.transparent,
              borderRadius: BorderRadius.circular(4),
              border: Border.all(
                color: value ? tokens.znnGreen : tokens.textMuted,
                width: 1.5,
              ),
            ),
            child: value
                ? Icon(
                    Icons.check_rounded,
                    size: 12,
                    color: tokens.gradientButtonForeground,
                  )
                : null,
          ),
        ),
      ),
    );
  }

  void _onSingleCancelled(BuildContext context, Hash id) {
    setState(() {
      _selectedFusionIds.remove(id);
      _collapsingFusionIds.add(id);
    });
    Future<void>.delayed(const Duration(milliseconds: 220), () {
      if (!mounted || !context.mounted) {
        return;
      }
      _refreshAll(context);
      setState(() => _collapsingFusionIds.remove(id));
    });
  }

  Future<CancelPlasmaState?> _awaitNextCancelResult(
    CancelPlasmaBloc cancelBloc,
  ) {
    final Completer<CancelPlasmaState?> completer =
        Completer<CancelPlasmaState?>();
    _batchCancelCompleter = completer;

    void finish(CancelPlasmaState? state) {
      final StreamSubscription<CancelPlasmaState>? sub = _batchCancelSub;
      _batchCancelSub = null;
      if (sub != null) {
        unawaited(sub.cancel());
      }
      if (identical(_batchCancelCompleter, completer)) {
        _batchCancelCompleter = null;
      }
      if (!completer.isCompleted) {
        completer.complete(state);
      }
    }

    _batchCancelSub = cancelBloc.stream.listen(
      (CancelPlasmaState s) {
        if (s is CancelPlasmaDone || s is CancelPlasmaFailure) {
          finish(s);
        }
      },
      onError: (Object _, StackTrace _) => finish(null),
      onDone: () => finish(null),
    );
    return completer.future;
  }

  Future<void> _cancelSelectedFusions(BuildContext context) async {
    if (_batchCancelling || _selectedFusionIds.isEmpty) {
      return;
    }
    final List<Hash> hashes = _selectedFusionIds.toList();
    final int totalRequested = hashes.length;
    final CancelPlasmaBloc cancelBloc = context.read<CancelPlasmaBloc>();
    int succeededCount = 0;
    int failedCount = 0;
    SyriusException? firstFailure;

    setState(() => _batchCancelling = true);
    try {
      for (final Hash id in hashes) {
        if (!mounted || cancelBloc.isClosed) {
          break;
        }
        final Future<CancelPlasmaState?> resultFuture =
            _awaitNextCancelResult(cancelBloc);
        if (cancelBloc.isClosed) {
          break;
        }
        cancelBloc.add(CancelPlasmaRequested(plasmaHash: id));
        final CancelPlasmaState? result = await resultFuture;
        if (result == null) {
          break;
        }
        if (result is CancelPlasmaDone) {
          succeededCount++;
          if (mounted) {
            setState(() {
              _selectedFusionIds.remove(id);
              _collapsingFusionIds.add(id);
            });
          }
        } else if (result is CancelPlasmaFailure) {
          failedCount++;
          firstFailure ??= result.exception;
        }
      }

      if (failedCount > 0 && mounted && context.mounted) {
        final String summary = succeededCount > 0
            ? context.l10n.cancelledOfTotalFusesFailed(
                succeededCount,
                totalRequested,
                failedCount,
              )
            : context.l10n.failedToCancelFusesCount(failedCount);
        await NotificationUtils.sendNotificationError(
          firstFailure ?? SyriusException(summary),
          summary,
        );
      } else if (succeededCount > 0 &&
          mounted &&
          context.mounted &&
          sl.isRegistered<NotificationsBloc>()) {
        final String successSummary = context.l10n.cancelledFusesCount(
          succeededCount,
        );
        await sl.get<NotificationsBloc>().addNotification(
          WalletNotification(
            title: successSummary,
            timestamp: DateTime.now().millisecondsSinceEpoch,
            details: successSummary,
            type: NotificationType.confirm,
          ),
        );
      }

      if (succeededCount > 0) {
        await Future<void>.delayed(const Duration(milliseconds: 220));
      }
      if (mounted && context.mounted) {
        _refreshAll(context);
        setState(_collapsingFusionIds.clear);
      }
    } finally {
      final StreamSubscription<CancelPlasmaState>? sub = _batchCancelSub;
      _batchCancelSub = null;
      if (sub != null) {
        unawaited(sub.cancel());
      }
      if (mounted) {
        setState(() => _batchCancelling = false);
      }
    }
  }

  void _refreshAll(BuildContext context) {
    final Address addr = Address.parse(kSelectedAddress!);
    context.read<FusedPlasmaBloc>().add(
      InfiniteListRefreshRequested(address: addr),
    );
    context.read<PlasmaStatsBloc>().add(const InfiniteListRefreshRequested());
    sl<MultipleBalanceBloc>().add(
      MultipleBalanceFetch(
        addresses: kDefaultAddressList.whereType<String>().toList(),
      ),
    );
  }

  static bool _isLowPlasma(int plasma) {
    if (plasma <= 0) {
      return false;
    }
    final PlasmaTier tier = classifyPlasmaTier(plasma);
    return tier == PlasmaTier.low || tier == PlasmaTier.insufficient;
  }

  static String _plasmaLevel(BuildContext context, int plasma) {
    if (plasma <= 0) {
      return context.l10n.noneCaps;
    }
    return switch (classifyPlasmaTier(plasma)) {
      PlasmaTier.high => context.l10n.highCaps,
      PlasmaTier.average => context.l10n.avgCaps,
      PlasmaTier.low || PlasmaTier.insufficient => context.l10n.lowCaps,
    };
  }

  static String _formatRaw(BigInt raw, int decimals) {
    final String s = raw.addDecimals(decimals);
    final double? n = double.tryParse(s);
    return n != null ? _amountFormat.format(n) : s;
  }

  static String _formatDuration(Duration d) {
    final int h = d.inHours;
    final int m = d.inMinutes.remainder(60);
    if (h > 0) {
      return '$h h $m m';
    }
    return '${math.max(m, 1)} m';
  }

  static String _shorten(String address) {
    if (address.length <= 14) {
      return address;
    }
    return '${address.substring(0, 6)}…'
        '${address.substring(address.length - 4)}';
  }
}

class _BreathingPlasmaBolt extends StatefulWidget {
  const _BreathingPlasmaBolt({
    required this.pinkColor,
    required this.blueColor,
  });

  final Color pinkColor;
  final Color blueColor;

  @override
  State<_BreathingPlasmaBolt> createState() => _BreathingPlasmaBoltState();
}

class _BreathingPlasmaBoltState extends State<_BreathingPlasmaBolt>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 3),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final bool canAnimate =
        !MediaQuery.disableAnimationsOf(context) &&
        WidgetsBinding.instance is WidgetsFlutterBinding;
    if (!canAnimate) {
      _controller
        ..stop()
        ..value = 0.5;
    } else if (!_controller.isAnimating) {
      _controller.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 120,
      height: 120,
      child: Stack(
        alignment: Alignment.center,
        children: <Widget>[
          AnimatedBuilder(
            animation: _controller,
            builder: (_, _) {
              final double t = Curves.easeInOut.transform(_controller.value);
              final double scale = 1.0 + (0.12 * t);
              final double opacity = 1.0 - (0.20 * t);
              return Transform.scale(
                scale: scale,
                child: Opacity(
                  opacity: opacity,
                  child: Container(
                    width: 104,
                    height: 104,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(
                        colors: <Color>[
                          widget.pinkColor.withValues(alpha: 0.78),
                          widget.blueColor.withValues(alpha: 0.48),
                          Colors.transparent,
                        ],
                        stops: const <double>[0, 0.55, 1],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
          const Icon(
            Icons.bolt_rounded,
            size: 54,
            color: Colors.white,
          ),
        ],
      ),
    );
  }
}
