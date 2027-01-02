import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:reown_walletkit/reown_walletkit.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/model/model.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/notifications/bloc/notifications_list_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/notifications/data/notifications_repository.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/exceptions/exceptions.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/extensions/buildcontext_extension.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/theming/syrius_theme_tokens.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/widgets/redesign/syrius_buttons.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/widgets/redesign/syrius_controls.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/widgets/redesign/syrius_modal.dart';
import 'package:zenon_syrius_wallet_flutter/services/i_web3wallet_service.dart';
import 'package:zenon_syrius_wallet_flutter/utils/notification_utils.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';

/// Actionable pending approval item surfaced in the `Needs you` section of
/// [SyriusNotificationDrawer] (Screen 04 `#home-bell`).
@immutable
class PendingApprovalItem {
  /// Creates a [PendingApprovalItem].
  const PendingApprovalItem({
    required this.id,
    required this.source,
    required this.description,
    required this.onApprove,
    required this.onDecline,
    this.timestampMs,
  });

  /// Unique identifier (e.g. WalletConnect request ID).
  final String id;

  /// Requesting dApp domain or label (e.g. `bridge.zenon.foo`).
  final String source;

  /// Concise description of what approval is requested.
  final String description;

  /// Optional creation timestamp in epoch milliseconds.
  final int? timestampMs;

  /// Called when the user presses `Approve`. Returns `true` only if the
  /// underlying request was actually answered/resolved and can be removed.
  final Future<bool> Function() onApprove;

  /// Called when the user presses `Decline`. Returns `true` only if the
  /// underlying request was actually declined/resolved and can be removed.
  final Future<bool> Function() onDecline;
}

/// Frosted right slide-over Notification Drawer matching Screen 04
/// (`width: 380`, glass blur, `Needs you` actionable items, folded consecutive
/// duplicate events, semantic per-type icons).
class SyriusNotificationDrawer extends StatelessWidget {
  /// Creates a [SyriusNotificationDrawer].
  const SyriusNotificationDrawer({
    required this.onClose,
    this.pendingApprovals,
    this.onOpenAppsSettings,
    this.repository,
    this.notificationsListBloc,
    this.width,
    this.isBottomSheet = false,
    super.key,
  });

  /// Callback closing the drawer.
  final VoidCallback onClose;

  /// Optional explicit list of actionable pending approvals (primarily for
  /// tests; falls back to live [IWeb3WalletService] pending session requests).
  final List<PendingApprovalItem>? pendingApprovals;

  /// Optional callback navigating to Settings -> Apps to review a dApp
  /// request.
  final VoidCallback? onOpenAppsSettings;

  /// Optional notifications repository override (defaults to
  /// [HiveNotificationsRepository]).
  final NotificationsRepository? repository;

  /// Optional injected [NotificationsListBloc] for widget tests.
  final NotificationsListBloc? notificationsListBloc;

  /// Optional explicit drawer width; defaults to `min(380, viewportWidth)` for
  /// side drawers and `double.infinity` when [isBottomSheet] is `true`.
  final double? width;

  /// Whether this drawer is presented inside a mobile bottom sheet rather than
  /// a desktop right slide-over panel.
  final bool isBottomSheet;

  @override
  Widget build(BuildContext context) {
    final Widget body = _DrawerBody(
      onClose: onClose,
      pendingApprovals: pendingApprovals,
      onOpenAppsSettings: onOpenAppsSettings,
      width: width,
      isBottomSheet: isBottomSheet,
    );
    final NotificationsListBloc? injectedBloc = notificationsListBloc;
    if (injectedBloc != null) {
      return BlocProvider<NotificationsListBloc>.value(
        value: injectedBloc,
        child: body,
      );
    }
    return BlocProvider<NotificationsListBloc>(
      create: (_) =>
          NotificationsListBloc(
            repository: repository ?? const HiveNotificationsRepository(),
          )..add(const NotificationsListStarted()),
      child: body,
    );
  }
}

class _DrawerBody extends StatefulWidget {
  const _DrawerBody({
    required this.onClose,
    this.pendingApprovals,
    this.onOpenAppsSettings,
    this.width,
    this.isBottomSheet = false,
  });

  final VoidCallback onClose;
  final List<PendingApprovalItem>? pendingApprovals;
  final VoidCallback? onOpenAppsSettings;
  final double? width;
  final bool isBottomSheet;

  @override
  State<_DrawerBody> createState() => _DrawerBodyState();
}

class _DrawerBodyState extends State<_DrawerBody> {
  final Set<String> _handledApprovalIds = <String>{};
  final Set<String> _busyApprovalIds = <String>{};

  List<PendingApprovalItem> _resolvePendingApprovals(BuildContext context) {
    if (widget.pendingApprovals != null) {
      return widget.pendingApprovals!
          .where((PendingApprovalItem e) => !_handledApprovalIds.contains(e.id))
          .toList();
    }
    if (!sl.isRegistered<IWeb3WalletService>()) {
      return const <PendingApprovalItem>[];
    }
    try {
      final IWeb3WalletService wc = sl<IWeb3WalletService>();
      final List<PendingApprovalItem> out = <PendingApprovalItem>[];

      final Map<String, ProposalData> pendingProposals = wc
          .getPendingSessionProposals();
      for (final MapEntry<String, ProposalData> entry
          in pendingProposals.entries) {
        final String itemId = 'proposal_${entry.key}';
        if (_handledApprovalIds.contains(itemId)) {
          continue;
        }
        final ProposalData proposal = entry.value;
        final String peerName = proposal.proposer.metadata.name.trim().isEmpty
            ? context.l10n.webApp
            : proposal.proposer.metadata.name.trim();
        final String peerUrl = proposal.proposer.metadata.url.trim();
        out.add(
          PendingApprovalItem(
            id: itemId,
            source: peerName,
            description: peerUrl.isNotEmpty
                ? peerUrl
                : context.l10n.walletConnect,
            onApprove: () => wc.reviewPendingSessionProposal(entry.key),
            onDecline: () => wc.declinePendingSessionProposal(entry.key),
          ),
        );
      }

      final Map<String, SessionRequest> pendingRequests = wc
          .getPendingSessionRequests();
      if (pendingRequests.isNotEmpty) {
        final Map<String, SessionData> sessions = wc.getActiveSessions();
        for (final MapEntry<String, SessionRequest> entry
            in pendingRequests.entries) {
          final String itemId = 'request_${entry.key}';
          if (_handledApprovalIds.contains(itemId)) {
            continue;
          }
          final SessionRequest req = entry.value;
          final SessionData? session = sessions[req.topic];
          final String peerName =
              (session?.peer.metadata.name ?? '').trim().isEmpty
              ? context.l10n.webApp
              : session!.peer.metadata.name.trim();
          out.add(
            PendingApprovalItem(
              id: itemId,
              source: peerName,
              description: req.method,
              onApprove: () => wc.reviewPendingSessionRequest(entry.key),
              onDecline: () => wc.declinePendingSessionRequest(entry.key),
            ),
          );
        }
      }
      return out;
    } on Object {
      return const <PendingApprovalItem>[];
    }
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool isDark = context.isDarkMode;

    final double resolvedWidth = widget.isBottomSheet
        ? (widget.width ?? double.infinity)
        : (widget.width ?? math.min(380, MediaQuery.sizeOf(context).width));

    final Widget panelContent = Container(
      width: resolvedWidth,
      decoration: BoxDecoration(
        color: widget.isBottomSheet ? tokens.surface : tokens.glassSurface,
        border: widget.isBottomSheet
            ? null
            : Border(left: BorderSide(color: tokens.border)),
        borderRadius: widget.isBottomSheet
            ? const BorderRadius.vertical(top: Radius.circular(18))
            : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (widget.isBottomSheet) ...<Widget>[
            const SizedBox(height: 10),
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
          ],
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 11, 10, 11),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    context.l10n.notifications,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                      color: tokens.textPrimary,
                    ),
                  ),
                ),
                BlocBuilder<NotificationsListBloc, NotificationsListState>(
                  builder:
                      (BuildContext context, NotificationsListState state) {
                        final bool hasItems =
                            state is NotificationsListPopulated &&
                            state.notifications.isNotEmpty;
                        return SyriusGhostButton(
                          label: context.l10n.clear,
                          fontSize: 12,
                          onPressed: hasItems
                              ? () => _confirmClearAll(context)
                              : null,
                        );
                      },
                ),
                IconButton(
                  iconSize: 16,
                  splashRadius: 15,
                  color: tokens.textMuted,
                  onPressed: widget.onClose,
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: tokens.border),
          Expanded(
            child: BlocConsumer<NotificationsListBloc, NotificationsListState>(
              listenWhen:
                  (
                    NotificationsListState previous,
                    NotificationsListState current,
                  ) {
                    if (current is! NotificationsListPopulated ||
                        current.actionError == null) {
                      return false;
                    }
                    return previous is! NotificationsListPopulated ||
                        previous.errorNonce != current.errorNonce;
                  },
              listener: (BuildContext context, NotificationsListState state) {
                if (state is! NotificationsListPopulated ||
                    state.actionError == null) {
                  return;
                }
                final String title = switch (state.actionError!) {
                  NotificationsListActionError.delete =>
                    context.l10n.errorDeletingNotification,
                  NotificationsListActionError.clearAll =>
                    context.l10n.errorClearingNotifications,
                };
                unawaited(
                  NotificationUtils.showForegroundError(
                    context,
                    state.actionException ?? FailureException(message: title),
                    title,
                  ),
                );
              },
              builder: (BuildContext context, NotificationsListState state) {
                return switch (state) {
                  NotificationsListInitial() ||
                  NotificationsListLoading() => const SyriusLoadingWidget(),
                  NotificationsListFailure(:final SyriusException exception) =>
                    SyriusErrorWidget(exception),
                  NotificationsListPopulated(
                    :final List<StoredWalletNotification> notifications,
                  ) =>
                    _buildList(context, tokens, notifications),
                };
              },
            ),
          ),
        ],
      ),
    );

    if (widget.isBottomSheet) {
      return panelContent;
    }

    return TweenAnimationBuilder<double>(
      duration: const Duration(milliseconds: 240),
      curve: const Cubic(0.2, 0.8, 0.2, 1),
      tween: Tween<double>(begin: 0, end: 1),
      builder: (_, double t, Widget? child) {
        return Opacity(
          opacity: t.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(24 * (1 - t), 0),
            child: child,
          ),
        );
      },
      child: DecoratedBox(
        decoration: BoxDecoration(
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.38 : 0.16),
              blurRadius: 48,
              offset: const Offset(-18, 0),
            ),
          ],
        ),
        child: ClipRect(
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
            child: panelContent,
          ),
        ),
      ),
    );
  }

  Widget _buildList(
    BuildContext context,
    SyriusThemeTokens tokens,
    List<StoredWalletNotification> items,
  ) {
    final List<PendingApprovalItem> approvals = _resolvePendingApprovals(
      context,
    );
    if (items.isEmpty && approvals.isEmpty) {
      return SyriusEmptyState(message: context.l10n.noNotifications);
    }

    final DateTime now = DateTime.now();
    final DateTime todayStart = DateTime(now.year, now.month, now.day);
    final DateTime yesterdayStart = todayStart.subtract(
      const Duration(days: 1),
    );

    final List<StoredWalletNotification> today = <StoredWalletNotification>[];
    final List<StoredWalletNotification> yesterday =
        <StoredWalletNotification>[];
    final List<StoredWalletNotification> earlier = <StoredWalletNotification>[];

    for (final StoredWalletNotification entry in items) {
      final int? ts = entry.notification.timestamp;
      if (ts == null) {
        earlier.add(entry);
        continue;
      }
      final DateTime dt = DateTime.fromMillisecondsSinceEpoch(ts);
      if (!dt.isBefore(todayStart)) {
        today.add(entry);
      } else if (!dt.isBefore(yesterdayStart)) {
        yesterday.add(entry);
      } else {
        earlier.add(entry);
      }
    }

    return ListView(
      padding: const EdgeInsets.only(bottom: 16),
      children: <Widget>[
        if (approvals.isNotEmpty) ...<Widget>[
          _SectionLabel(label: context.l10n.needsYou),
          for (final PendingApprovalItem item in approvals)
            _buildApprovalCard(context, tokens, item),
        ],
        if (today.isNotEmpty) ...<Widget>[
          _SectionLabel(label: context.l10n.today),
          ..._foldRuns(today).map((_NotificationRun run) => _RunRow(run: run)),
        ],
        if (yesterday.isNotEmpty) ...<Widget>[
          _SectionLabel(label: context.l10n.yesterday),
          ..._foldRuns(
            yesterday,
          ).map((_NotificationRun run) => _RunRow(run: run)),
        ],
        if (earlier.isNotEmpty) ...<Widget>[
          _SectionLabel(label: context.l10n.earlier),
          ..._foldRuns(
            earlier,
          ).map((_NotificationRun run) => _RunRow(run: run)),
        ],
      ],
    );
  }

  Widget _buildApprovalCard(
    BuildContext context,
    SyriusThemeTokens tokens,
    PendingApprovalItem item,
  ) {
    final bool busy = _busyApprovalIds.contains(item.id);
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
      color: tokens.surfaceElevated,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.link_rounded, size: 15, color: tokens.warning),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  item.source,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: tokens.textPrimary,
                  ),
                ),
              ),
              Text(
                _relativeTime(item.timestampMs),
                style: tokens.monoStyle(
                  fontSize: 11.5,
                  color: tokens.textMuted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            item.description,
            style: TextStyle(fontSize: 13, color: tokens.textSecondary),
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              SyriusGradientButton(
                label: context.l10n.approve,
                height: 30,
                fontSize: 12.5,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                isLoading: busy,
                onPressed: busy
                    ? null
                    : () => _handleApproval(item, approve: true),
              ),
              const SizedBox(width: 8),
              SyriusPillButton(
                label: context.l10n.decline,
                compact: true,
                height: 30,
                onPressed: busy
                    ? null
                    : () => _handleApproval(item, approve: false),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _handleApproval(
    PendingApprovalItem item, {
    required bool approve,
  }) async {
    setState(() => _busyApprovalIds.add(item.id));
    bool resolved = false;
    try {
      resolved = approve ? await item.onApprove() : await item.onDecline();
    } on Object {
      resolved = false;
    } finally {
      if (mounted) {
        setState(() {
          _busyApprovalIds.remove(item.id);
          if (resolved) {
            _handledApprovalIds.add(item.id);
          }
        });
      }
    }
  }

  List<_NotificationRun> _foldRuns(List<StoredWalletNotification> entries) {
    final List<_NotificationRun> runs = <_NotificationRun>[];
    for (final StoredWalletNotification entry in entries) {
      final WalletNotification n = entry.notification;
      if (runs.isNotEmpty) {
        final _NotificationRun prev = runs.last;
        final WalletNotification prevN = prev.entries.first.notification;
        final bool sameKind =
            prevN.type == n.type &&
            (prevN.title ?? '').trim() == (n.title ?? '').trim() &&
            n.type != NotificationType.error;
        if (sameKind) {
          prev.entries.add(entry);
          continue;
        }
      }
      runs.add(_NotificationRun(entries: <StoredWalletNotification>[entry]));
    }
    return runs;
  }

  Future<void> _confirmClearAll(BuildContext context) async {
    final NotificationsListBloc bloc = context.read<NotificationsListBloc>();
    final bool? confirmed = await showSyriusConfirmDialog(
      context: context,
      title: context.l10n.clearAllNotifications,
      description: context.l10n.deleteAllNotificationsCannotBeUndone,
      confirmLabel: context.l10n.clear,
      destructive: true,
    );
    if ((confirmed ?? false) && !bloc.isClosed) {
      bloc.add(const NotificationsClearAllRequested());
    }
  }
}

class _NotificationRun {
  _NotificationRun({required this.entries});

  final List<StoredWalletNotification> entries;
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
      child: Text(
        label.toUpperCase(),
        style: context.syriusTheme.microLabelStyle(),
      ),
    );
  }
}

class _RunRow extends StatefulWidget {
  const _RunRow({required this.run});

  final _NotificationRun run;

  @override
  State<_RunRow> createState() => _RunRowState();
}

class _RunRowState extends State<_RunRow> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final List<StoredWalletNotification> entries = widget.run.entries;
    if (entries.length == 1) {
      return _NotificationRow(entry: entries.first);
    }

    final WalletNotification first = entries.first.notification;
    final (IconData iconData, Color iconColor) = _notificationVisuals(
      tokens,
      first,
      muted: true,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        InkWell(
          onTap: () => setState(() => _expanded = !_expanded),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
            child: Row(
              children: <Widget>[
                Icon(iconData, size: 15, color: iconColor),
                const SizedBox(width: 10),
                Expanded(
                  child: Row(
                    children: <Widget>[
                      Flexible(
                        child: Text.rich(
                          overflow: TextOverflow.ellipsis,
                          TextSpan(
                            style: TextStyle(
                              fontSize: 13,
                              color: tokens.textSecondary,
                            ),
                            children: <InlineSpan>[
                              TextSpan(
                                text: (first.title ?? '').trim().isEmpty
                                    ? context.l10n.blockPublished
                                    : first.title!,
                              ),
                              TextSpan(
                                text: ' × ${entries.length}',
                                style: tokens.monoStyle(
                                  fontSize: 12.5,
                                  color: tokens.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      AnimatedRotation(
                        turns: _expanded ? 0.5 : 0,
                        duration: const Duration(milliseconds: 200),
                        child: Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 14,
                          color: tokens.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  _relativeTime(first.timestamp),
                  style: tokens.monoStyle(
                    fontSize: 11.5,
                    color: tokens.textMuted,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (_expanded)
          Container(
            color: tokens.surfaceElevated.withValues(alpha: 0.55),
            padding: const EdgeInsets.only(left: 14),
            child: Column(
              children: entries
                  .map(
                    (StoredWalletNotification e) =>
                        _NotificationRow(entry: e, dense: true),
                  )
                  .toList(),
            ),
          ),
      ],
    );
  }
}

class _NotificationRow extends StatelessWidget {
  const _NotificationRow({required this.entry, this.dense = false});

  final StoredWalletNotification entry;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final WalletNotification n = entry.notification;
    final (IconData iconData, Color iconColor) = _notificationVisuals(
      tokens,
      n,
    );

    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: 16,
        vertical: dense ? 6 : 9,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(iconData, size: 15, color: iconColor),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  n.title ?? '',
                  style: TextStyle(
                    fontSize: dense ? 12.5 : 13.5,
                    fontWeight: FontWeight.w400,
                    color: tokens.textPrimary,
                  ),
                ),
                if ((n.details ?? '').isNotEmpty) ...<Widget>[
                  const SizedBox(height: 2),
                  Text(
                    n.details!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: tokens.textSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          Text(
            _relativeTime(n.timestamp),
            style: tokens.monoStyle(fontSize: 11.5, color: tokens.textMuted),
          ),
        ],
      ),
    );
  }
}

(IconData, Color) _notificationVisuals(
  SyriusThemeTokens tokens,
  WalletNotification n, {
  bool muted = false,
}) {
  final String titleLower = (n.title ?? '').toLowerCase();
  if (titleLower.startsWith('zap')) {
    return (Icons.bolt_rounded, tokens.pinkInk);
  }
  if (titleLower.contains('block published') || muted) {
    return (Icons.check_circle_outline_rounded, tokens.textMuted);
  }
  return switch (n.type) {
    NotificationType.error => (Icons.warning_amber_rounded, tokens.error),
    NotificationType.paymentReceived => (
      Icons.arrow_downward_rounded,
      tokens.znnInk,
    ),
    NotificationType.paymentSent => (Icons.check_rounded, tokens.znnInk),
    NotificationType.rewardReceived => (Icons.toll_outlined, tokens.textMuted),
    NotificationType.generatingPlasma => (Icons.bolt_rounded, tokens.qsrInk),
    NotificationType.confirm => (Icons.link_rounded, tokens.warning),
    NotificationType.stakingDeactivated => (
      Icons.warning_amber_rounded,
      tokens.warning,
    ),
    _ => (Icons.check_circle_outline_rounded, tokens.textMuted),
  };
}

String _relativeTime(int? timestampMs) {
  if (timestampMs == null) {
    return 'now';
  }
  final Duration diff = DateTime.now().difference(
    DateTime.fromMillisecondsSinceEpoch(timestampMs),
  );
  if (diff.inMinutes < 1) {
    return 'now';
  }
  if (diff.inHours < 1) {
    return '${diff.inMinutes} min';
  }
  if (diff.inDays < 1) {
    return '${diff.inHours} h';
  }
  return '${diff.inDays} d';
}
