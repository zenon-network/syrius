import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import 'package:zenon_syrius_wallet_flutter/chains/chains.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Refreshes active-address-scoped wallet BLoCs (Activity, Pillars/Delegation,
/// and Plasma stats) consistently whenever the user switches the selected
/// address on mobile.
void refreshMobileAddressScopedBlocs(BuildContext context, String address) {
  if (address.isEmpty) {
    return;
  }
  final Address parsed = Address.parse(address);

  _tryReadBloc<LatestTransactionsBloc>(
    context,
  )?.add(InfiniteListRefreshRequested(address: parsed));
  _tryReadBloc<PendingTransactionsBloc>(
    context,
  )?.add(InfiniteListRefreshRequested(address: parsed));
  _tryReadBloc<DelegationStatsBloc>(
    context,
  )?.add(FetchRequestData(address: parsed));
  _tryReadBloc<PillarsByOwnerBloc>(
    context,
  )?.add(FetchRequestData(address: parsed));
  _tryReadBloc<PillarRewardsHistoryBloc>(
    context,
  )?.add(FetchRequestData(address: parsed));
  _tryReadBloc<StakingRewardsHistoryBloc>(
    context,
  )?.add(FetchRequestData(address: parsed));
  _tryReadBloc<SentinelRewardsHistoryBloc>(
    context,
  )?.add(FetchRequestData(address: parsed));
  _tryReadBloc<PlasmaStatsBloc>(
    context,
  )?.add(const InfiniteListRefreshRequested());
}

T? _tryReadBloc<T extends Object>(BuildContext context) {
  try {
    return context.read<T>();
  } on Object {
    if (sl.isRegistered<T>()) {
      return sl<T>();
    }
    return null;
  }
}

/// Mobile adaptation of the Syrius desktop Home screen (Screens 01–06).
///
/// Preserves the signature [SyriusHeroBanner], mono ZNN/QSR balance stack,
/// inline [SyriusPlasmaBar], gradient/pill CTA row, tokens card, and pending
/// transactions card in a single-column touch-first scroll layout.
class MobileWalletTab extends StatelessWidget {
  /// Creates a [MobileWalletTab].
  const MobileWalletTab({
    required this.network,
    required this.onSendPressed,
    required this.onReceivePressed,
    required this.onScanQrPressed,
    required this.onPlasmaPressed,
    required this.onRefreshRequested,
    this.onBackUpPressed,
    this.backupStatusCubit,
    this.backupSecurityHooks,
    this.confirmSeedBuilder,
    super.key,
  });

  /// Active network context for the wallet view.
  final WalletNetwork network;

  /// Invoked when the user taps the Send button.
  final VoidCallback onSendPressed;

  /// Invoked when the user taps the Receive button.
  final VoidCallback onReceivePressed;

  /// Invoked when the user taps the Scan QR button.
  final VoidCallback onScanQrPressed;

  /// Invoked when the user taps the inline Plasma meter.
  final VoidCallback onPlasmaPressed;

  /// Invoked on pull-to-refresh.
  final Future<void> Function() onRefreshRequested;

  /// Optional callback invoked when the user taps a backup reminder CTA.
  final VoidCallback? onBackUpPressed;

  /// Optional wallet backup status cubit override for standalone rendering or
  /// widget tests.
  final WalletBackupStatusCubit? backupStatusCubit;

  /// Optional security hooks passed when launching the guided backup flow
  /// directly from standalone [MobileWalletTab] rendering.
  final WalletBackupSecurityHooks? backupSecurityHooks;

  /// Optional 3-word quiz builder seam passed when launching guided backup
  /// directly.
  final SeedSpotCheckQuizBuilder? confirmSeedBuilder;

  static final NumberFormat _amountFormat = NumberFormat('#,##0.####');

  String _shorten(String address) {
    if (address.length <= 14) {
      return address;
    }
    final String prefix = address.substring(0, 7);
    final String suffix = address.substring(address.length - 5);
    return '$prefix…$suffix';
  }

  String _formatBalance(BigInt raw, int decimals, {required bool hidden}) {
    if (hidden) {
      return '••••••';
    }
    final double val = double.tryParse(raw.addDecimals(decimals)) ?? 0;
    return _amountFormat.format(val);
  }

  Future<void> _copyAddress(BuildContext context, String address) async {
    if (address.isEmpty) {
      return;
    }
    await Clipboard.setData(ClipboardData(text: address));
    if (!context.mounted) {
      return;
    }
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(context.l10n.addressCopied)));
  }

  Future<void> _showAddressSwitcherSheet(BuildContext context) async {
    final List<String> addresses = kDefaultAddressList
        .whereType<String>()
        .where((String a) => a.isNotEmpty)
        .toList(growable: false);
    if (addresses.isEmpty) {
      return;
    }
    final SyriusThemeTokens tokens = context.syriusTheme;
    final String? picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: tokens.surface,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
        side: BorderSide(color: tokens.border),
      ),
      builder: (BuildContext sheetContext) {
        return SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.75,
            ),
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                16,
                12,
                16,
                20 + MediaQuery.viewInsetsOf(sheetContext).bottom,
              ),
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
                  const SizedBox(height: 14),
                  Text(
                    context.l10n.selectAddress,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: tokens.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 10),
                  const SyriusDivider(),
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: addresses.length,
                      separatorBuilder: (_, _) => const SyriusDivider(),
                      itemBuilder: (_, int index) {
                        final String addr = addresses[index];
                        final bool isSelected = addr == kSelectedAddress;
                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 2,
                          ),
                          leading: Icon(
                            isSelected
                                ? Icons.check_circle_rounded
                                : Icons.radio_button_unchecked_rounded,
                            color: isSelected
                                ? tokens.znnGreen
                                : tokens.textMuted,
                            size: 20,
                          ),
                          title: Text(
                            ZenonAddressUtils.getLabel(addr),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: isSelected
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                              color: tokens.textPrimary,
                            ),
                          ),
                          subtitle: Text(
                            _shorten(addr),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: tokens.monoStyle(
                              fontSize: 12,
                              color: tokens.textMuted,
                            ),
                          ),
                          onTap: () => Navigator.of(sheetContext).pop(addr),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );

    if (picked == null || picked == kSelectedAddress || !context.mounted) {
      return;
    }
    context.read<SelectedAddressNotifier>().changeSelectedAddress(picked);
    refreshMobileAddressScopedBlocs(context, picked);
  }

  WalletBackupStatusCubit? _resolveBackupCubit(BuildContext context) {
    if (backupStatusCubit != null) {
      return backupStatusCubit;
    }
    try {
      return context.read<WalletBackupStatusCubit>();
    } on Object {
      return null;
    }
  }

  void _triggerBackupFlow(
    BuildContext context,
    WalletBackupStatusCubit? backupCubit,
  ) {
    final VoidCallback? callback = onBackUpPressed;
    if (callback != null) {
      callback();
      return;
    }
    unawaited(
      openGuidedWalletBackup(
        context: context,
        backupStatusCubit: backupCubit,
        securityHooks: backupSecurityHooks,
        confirmSeedBuilder: confirmSeedBuilder,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final AppUiPreferencesNotifier uiPrefs = context
        .watch<AppUiPreferencesNotifier>();
    context.watch<SelectedAddressNotifier>();
    final String selected =
        kSelectedAddress ??
        kDefaultAddressList.whereType<String>().firstOrNull ??
        '';
    final WalletBackupStatusCubit? backupCubit = _resolveBackupCubit(context);

    Widget buildList(WalletBackupStatusState? backupState) {
      final Widget? backupBanner = _buildBackupBanner(
        context,
        tokens,
        backupCubit: backupCubit,
        backupState: backupState,
      );
      return RefreshIndicator(
        color: tokens.znnGreen,
        onRefresh: onRefreshRequested,
        child: ListView(
          key: const Key('mobile_wallet_tab_list_view'),
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
          children: <Widget>[
            if (backupBanner != null) ...<Widget>[
              backupBanner,
              const SizedBox(height: 12),
            ],
            _buildHeroBanner(context, tokens, uiPrefs, selected),
            const SizedBox(height: 12),
            _buildTokensCard(context, tokens, uiPrefs, selected),
            const SizedBox(height: 12),
            _buildPendingCard(context, tokens, uiPrefs),
          ],
        ),
      );
    }

    if (backupCubit == null) {
      return buildList(null);
    }

    return BlocBuilder<WalletBackupStatusCubit, WalletBackupStatusState>(
      bloc: backupCubit,
      builder: (BuildContext context, WalletBackupStatusState backupState) {
        return buildList(backupState);
      },
    );
  }

  Widget? _buildBackupBanner(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required WalletBackupStatusCubit? backupCubit,
    required WalletBackupStatusState? backupState,
  }) {
    if (backupState == null) {
      return null;
    }
    return switch (backupState.urgency) {
      BackupUrgency.none => null,
      BackupUrgency.criticalFunded => _buildCriticalBackupBanner(
        context,
        tokens,
        backupCubit: backupCubit,
      ),
      BackupUrgency.gentle => _buildGentleBackupCard(
        context,
        tokens,
        backupCubit: backupCubit,
      ),
    };
  }

  Widget _buildCriticalBackupBanner(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required WalletBackupStatusCubit? backupCubit,
  }) {
    return Container(
      key: const Key('mobile_wallet_critical_backup_banner'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: tokens.warningSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: tokens.warningBorder, width: 1.25),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Icon(
                Icons.warning_amber_rounded,
                size: 20,
                color: tokens.warning,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  context.l10n.backUpRecoveryPhraseToProtectFunds,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: tokens.textPrimary,
                    height: 1.35,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              Expanded(
                child: SyriusGradientButton(
                  key: const Key('mobile_wallet_backup_now_button'),
                  label: context.l10n.backUpNow,
                  icon: Icons.shield_outlined,
                  height: 38,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  expanded: true,
                  onPressed: () => _triggerBackupFlow(context, backupCubit),
                ),
              ),
              if (backupCubit != null) ...<Widget>[
                const SizedBox(width: 8),
                SyriusGhostButton(
                  key: const Key('mobile_wallet_backup_snooze_button'),
                  label: context.l10n.laterTwentyFourHours,
                  color: tokens.textSecondary,
                  onPressed: () {
                    unawaited(HapticFeedback.selectionClick());
                    unawaited(backupCubit.snooze());
                  },
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildGentleBackupCard(
    BuildContext context,
    SyriusThemeTokens tokens, {
    required WalletBackupStatusCubit? backupCubit,
  }) {
    return SyriusCard(
      key: const Key('mobile_wallet_gentle_backup_banner'),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: () => _triggerBackupFlow(context, backupCubit),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            child: Row(
              children: <Widget>[
                Icon(Icons.shield_outlined, size: 18, color: tokens.znnGreen),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    context.l10n.backupRecommendedTakesSixtySeconds,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      color: tokens.textSecondary,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: tokens.textMuted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeroBanner(
    BuildContext context,
    SyriusThemeTokens tokens,
    AppUiPreferencesNotifier uiPrefs,
    String selected,
  ) {
    final String? customLabel = selected.isNotEmpty
        ? kAddressLabelMap[selected]
        : null;
    final String addressLabel = (customLabel != null && customLabel.isNotEmpty)
        ? customLabel
        : context.l10n.addressNumber(1);
    final String shortAddr = _shorten(selected);

    return SyriusHeroBanner(
      padding: const EdgeInsets.all(16),
      child: BlocBuilder<MultipleBalanceBloc, MultipleBalanceState>(
        builder: (BuildContext context, MultipleBalanceState balState) {
          final AccountInfo? info = balState.data?[selected];
          final BigInt znnRaw = info?.znn() ?? BigInt.zero;
          final BigInt qsrRaw = info?.qsr() ?? BigInt.zero;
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

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: InkWell(
                      key: const Key('mobile_address_switcher_pill'),
                      borderRadius: BorderRadius.circular(8),
                      onTap: () =>
                          unawaited(_showAddressSwitcherSheet(context)),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Row(
                          children: <Widget>[
                            Flexible(
                              child: Text(
                                addressLabel.toUpperCase(),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: tokens.microLabelStyle(
                                  color: tokens.textSecondary,
                                ),
                              ),
                            ),
                            if (shortAddr.isNotEmpty) ...<Widget>[
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  shortAddr,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: tokens.monoStyle(
                                    fontSize: 11.5,
                                    color: tokens.textSecondary,
                                  ),
                                ),
                              ),
                            ],
                            const SizedBox(width: 2),
                            Icon(
                              Icons.keyboard_arrow_down_rounded,
                              size: 16,
                              color: tokens.textMuted,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints(
                      minWidth: 32,
                      minHeight: 32,
                    ),
                    padding: EdgeInsets.zero,
                    iconSize: 17,
                    color: tokens.textSecondary,
                    tooltip: context.l10n.copyAddress,
                    onPressed: selected.isEmpty
                        ? null
                        : () => unawaited(_copyAddress(context, selected)),
                    icon: const Icon(Icons.copy_rounded),
                  ),
                  IconButton(
                    key: const Key('mobile_hide_balances_button'),
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints(
                      minWidth: 32,
                      minHeight: 32,
                    ),
                    padding: EdgeInsets.zero,
                    iconSize: 18,
                    color: uiPrefs.hideBalances
                        ? tokens.znnGreen
                        : tokens.textSecondary,
                    tooltip: uiPrefs.hideBalances
                        ? context.l10n.showBalances
                        : context.l10n.hideBalances,
                    onPressed: uiPrefs.toggleHideBalances,
                    icon: Icon(
                      uiPrefs.hideBalances
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: <Widget>[
                  Flexible(
                    child: Text(
                      znnFormatted,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: tokens.monoStyle(
                        fontSize: 30,
                        fontWeight: FontWeight.w700,
                        color: tokens.textPrimary,
                        letterSpacing: -0.6,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    kZnnCoin.symbol,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: tokens.znnGreen,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: <Widget>[
                  Flexible(
                    child: Text(
                      qsrFormatted,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: tokens.monoStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    kQsrCoin.symbol,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: tokens.qsrBlue,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              _buildInlinePlasmaMeter(context, tokens, selected),
              const SizedBox(height: 16),
              Row(
                children: <Widget>[
                  Expanded(
                    child: SyriusGradientButton(
                      key: const Key('mobile_quick_send_button'),
                      label: context.l10n.send,
                      icon: Icons.arrow_upward_rounded,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      expanded: true,
                      onPressed: onSendPressed,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: SyriusPillButton(
                      key: const Key('mobile_quick_receive_button'),
                      label: context.l10n.receive,
                      icon: Icons.arrow_downward_rounded,
                      height: 40,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      onPressed: onReceivePressed,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Tooltip(
                    message: context.l10n.scanQr,
                    child: InkWell(
                      key: const Key('mobile_quick_scan_button'),
                      borderRadius: BorderRadius.circular(999),
                      onTap: onScanQrPressed,
                      child: Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: tokens.surfaceElevated,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: tokens.border),
                        ),
                        child: Icon(
                          Icons.qr_code_scanner_rounded,
                          size: 18,
                          color: tokens.textPrimary,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildInlinePlasmaMeter(
    BuildContext context,
    SyriusThemeTokens tokens,
    String selectedAddress,
  ) {
    final PlasmaStatsBloc? plasmaBloc = _tryReadPlasmaBloc(context);
    if (plasmaBloc == null) {
      return const SizedBox.shrink();
    }
    return BlocBuilder<PlasmaStatsBloc, InfiniteListState<PlasmaInfoWrapper>>(
      bloc: plasmaBloc,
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
            if (match == null &&
                selectedAddress.isEmpty &&
                entries.isNotEmpty) {
              match = entries.first;
            }
            final int currentPlasma = match?.plasmaInfo.currentPlasma ?? 0;
            final int maxPlasma = math.max(
              match?.plasmaInfo.maxPlasma ?? 100000,
              1,
            );
            final double progress = (currentPlasma / maxPlasma).clamp(0.0, 1.0);
            final int estimatedSends = currentPlasma ~/ 21000;
            final String levelLabel = currentPlasma >= 84000
                ? 'HIGH'
                : currentPlasma >= 42000
                ? 'MED'
                : currentPlasma > 0
                ? 'LOW'
                : 'NONE';

            return InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: onPlasmaPressed,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      Flexible(
                        child: Text(
                          context.l10n.plasma.toUpperCase(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: tokens.microLabelStyle(),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        levelLabel,
                        style: tokens.microLabelStyle(
                          color: currentPlasma > 0
                              ? tokens.textSecondary
                              : tokens.textMuted,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  SyriusPlasmaBar(progress: progress),
                  const SizedBox(height: 5),
                  Text(
                    context.l10n.enoughForAboutSends(estimatedSends),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: tokens.textSecondary,
                    ),
                  ),
                ],
              ),
            );
          },
    );
  }

  PlasmaStatsBloc? _tryReadPlasmaBloc(BuildContext context) {
    try {
      return context.read<PlasmaStatsBloc>();
    } on Object {
      return null;
    }
  }

  Widget _buildTokensCard(
    BuildContext context,
    SyriusThemeTokens tokens,
    AppUiPreferencesNotifier uiPrefs,
    String selected,
  ) {
    return BlocBuilder<MultipleBalanceBloc, MultipleBalanceState>(
      builder: (BuildContext context, MultipleBalanceState state) {
        final AccountInfo? info = state.data?[selected];
        final List<BalanceInfoListItem> extraTokens =
            (info?.balanceInfoList ?? <BalanceInfoListItem>[])
                .where(
                  (BalanceInfoListItem item) =>
                      item.token != null &&
                      item.token!.tokenStandard != kZnnCoin.tokenStandard &&
                      item.token!.tokenStandard != kQsrCoin.tokenStandard &&
                      (item.balance ?? BigInt.zero) > BigInt.zero,
                )
                .toList(growable: false);

        return SyriusCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        context.l10n.tokens,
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
                    SyriusStatusBadge(label: '${2 + extraTokens.length}'),
                  ],
                ),
              ),
              const SyriusDivider(),
              _buildTokenRow(
                tokens: tokens,
                symbol: kZnnCoin.symbol,
                name: 'Zenon',
                amount: _formatBalance(
                  info?.znn() ?? BigInt.zero,
                  kZnnCoin.decimals,
                  hidden: uiPrefs.hideBalances,
                ),
                accent: tokens.znnGreen,
              ),
              const SyriusDivider(),
              _buildTokenRow(
                tokens: tokens,
                symbol: kQsrCoin.symbol,
                name: 'Quasar',
                amount: _formatBalance(
                  info?.qsr() ?? BigInt.zero,
                  kQsrCoin.decimals,
                  hidden: uiPrefs.hideBalances,
                ),
                accent: tokens.qsrBlue,
              ),
              for (final BalanceInfoListItem item in extraTokens) ...<Widget>[
                const SyriusDivider(),
                _buildTokenRow(
                  tokens: tokens,
                  symbol: item.token!.symbol,
                  name: item.token!.name,
                  amount: _formatBalance(
                    item.balance ?? BigInt.zero,
                    item.token!.decimals,
                    hidden: uiPrefs.hideBalances,
                  ),
                  accent: tokens.ztsMagenta,
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildTokenRow({
    required SyriusThemeTokens tokens,
    required String symbol,
    required String name,
    required String amount,
    required Color accent,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: <Widget>[
          SyriusTokenAvatar(symbol: symbol, color: accent, size: 28),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  symbol,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: tokens.textPrimary,
                  ),
                ),
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: tokens.textMuted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 145),
            child: Text(
              amount,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
              style: tokens.monoStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: tokens.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPendingCard(
    BuildContext context,
    SyriusThemeTokens tokens,
    AppUiPreferencesNotifier uiPrefs,
  ) {
    return BlocBuilder<
      PendingTransactionsBloc,
      InfiniteListState<AccountBlock>
    >(
      builder: (BuildContext context, InfiniteListState<AccountBlock> state) {
        final List<AccountBlock> items = state.data ?? const <AccountBlock>[];
        return SyriusCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        context.l10n.toReceive,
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
                    SyriusStatusBadge(
                      label: '${items.length}',
                      tone: items.isEmpty
                          ? SyriusBadgeTone.neutral
                          : SyriusBadgeTone.info,
                      leadingDot: items.isNotEmpty,
                    ),
                  ],
                ),
              ),
              const SyriusDivider(),
              if (items.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    context.l10n.noPendingTransactions,
                    style: TextStyle(fontSize: 12.5, color: tokens.textMuted),
                  ),
                )
              else
                for (int i = 0; i < items.length; i++) ...<Widget>[
                  if (i > 0) const SyriusDivider(),
                  _buildPendingRow(context, tokens, uiPrefs, items[i]),
                ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildPendingRow(
    BuildContext context,
    SyriusThemeTokens tokens,
    AppUiPreferencesNotifier uiPrefs,
    AccountBlock block,
  ) {
    final String symbol = block.token?.symbol ?? kZnnCoin.symbol;
    final int decimals = block.token?.decimals ?? kZnnCoin.decimals;
    final String amountText = uiPrefs.hideBalances
        ? '•••• $symbol'
        : '+ ${_formatBalance(block.amount, decimals, hidden: false)} $symbol';

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
      child: Row(
        children: <Widget>[
          Icon(Icons.arrow_downward_rounded, size: 16, color: tokens.qsrBlue),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  amountText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tokens.monoStyle(
                    fontWeight: FontWeight.w600,
                    color: tokens.textPrimary,
                  ),
                ),
                Text(
                  _shorten(block.address.toString()),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tokens.monoStyle(
                    fontSize: 11.5,
                    color: tokens.textMuted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          SyriusStatusBadge(
            label: context.l10n.pending,
            tone: SyriusBadgeTone.info,
          ),
        ],
      ),
    );
  }
}
