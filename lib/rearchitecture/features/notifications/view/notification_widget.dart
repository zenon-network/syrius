import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/model/model.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/notifications/bloc/notifications_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/extensions/buildcontext_extension.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/theming/syrius_theme_tokens.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/widgets/redesign/syrius_surface.dart';
import 'package:zenon_syrius_wallet_flutter/utils/global.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';

/// Displays the currently active wallet notification as a frosted glass toast
/// with a 5-second draining progress bar that pauses on hover (Screen 04).
class NotificationWidget extends StatelessWidget {
  /// Creates a [NotificationWidget].
  const NotificationWidget({
    this.onSeeMorePressed,
    this.onDismissPressed,
    this.onNewNotificationCallback,
    this.popBeforeSeeMoreIsPressed = true,
    this.floating = false,
    this.autoDismissDuration = const Duration(seconds: 5),
    @visibleForTesting this._bloc,
    super.key,
  });

  /// Invoked when the user presses "See more".
  final VoidCallback? onSeeMorePressed;

  /// Invoked when the user dismisses the active notification toast.
  final VoidCallback? onDismissPressed;

  /// Invoked whenever a new notification is published.
  final VoidCallback? onNewNotificationCallback;

  /// Whether to pop back to [MainAppContainer.route] before invoking
  /// [onSeeMorePressed].
  final bool popBeforeSeeMoreIsPressed;

  /// Constrains the toast to the floating `312 px` corner card layout when
  /// positioned inside a [Stack] overlay (Screen 04 `#home-bell`).
  final bool floating;

  /// Duration before the toast automatically drains and dismisses.
  final Duration autoDismissDuration;

  final NotificationsBloc? _bloc;

  @override
  Widget build(BuildContext context) {
    final NotificationsBloc? injectedBloc = _bloc;
    if (injectedBloc != null) {
      return BlocProvider<NotificationsBloc>.value(
        value: injectedBloc,
        child: _ToastView(
          onSeeMorePressed: onSeeMorePressed,
          onDismissPressed: onDismissPressed,
          onNewNotificationCallback: onNewNotificationCallback,
          popBeforeSeeMoreIsPressed: popBeforeSeeMoreIsPressed,
          floating: floating,
          autoDismissDuration: autoDismissDuration,
        ),
      );
    }

    final NotificationsBloc? providedBloc = _findProvidedBloc(context);
    if (providedBloc != null) {
      return _ToastView(
        onSeeMorePressed: onSeeMorePressed,
        onDismissPressed: onDismissPressed,
        onNewNotificationCallback: onNewNotificationCallback,
        popBeforeSeeMoreIsPressed: popBeforeSeeMoreIsPressed,
        floating: floating,
        autoDismissDuration: autoDismissDuration,
      );
    }

    if (!sl.isRegistered<NotificationsBloc>()) {
      return const SizedBox.shrink();
    }

    return BlocProvider<NotificationsBloc>.value(
      value: sl<NotificationsBloc>(),
      child: _ToastView(
        onSeeMorePressed: onSeeMorePressed,
        onDismissPressed: onDismissPressed,
        onNewNotificationCallback: onNewNotificationCallback,
        popBeforeSeeMoreIsPressed: popBeforeSeeMoreIsPressed,
        floating: floating,
        autoDismissDuration: autoDismissDuration,
      ),
    );
  }

  NotificationsBloc? _findProvidedBloc(BuildContext context) {
    try {
      return BlocProvider.of<NotificationsBloc>(context);
    } on Object {
      return null;
    }
  }
}

class _ToastView extends StatefulWidget {
  const _ToastView({
    required this.onSeeMorePressed,
    required this.onDismissPressed,
    required this.onNewNotificationCallback,
    required this.popBeforeSeeMoreIsPressed,
    required this.floating,
    required this.autoDismissDuration,
  });

  final VoidCallback? onSeeMorePressed;
  final VoidCallback? onDismissPressed;
  final VoidCallback? onNewNotificationCallback;
  final bool popBeforeSeeMoreIsPressed;
  final bool floating;
  final Duration autoDismissDuration;

  @override
  State<_ToastView> createState() => _ToastViewState();
}

class _ToastViewState extends State<_ToastView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _drainController = AnimationController(
    vsync: this,
    duration: widget.autoDismissDuration,
  );
  int? _trackedRevision;
  bool _hovered = false;

  @override
  void initState() {
    super.initState();
    _drainController.addStatusListener(_onDrainStatusChanged);
  }

  @override
  void dispose() {
    _drainController
      ..removeStatusListener(_onDrainStatusChanged)
      ..dispose();
    super.dispose();
  }

  void _onDrainStatusChanged(AnimationStatus status) {
    if (status == AnimationStatus.completed &&
        mounted &&
        !_hovered &&
        _trackedRevision != null) {
      final int rev = _trackedRevision!;
      _trackedRevision = null;
      _dismissNotification(context, rev);
    }
  }

  void _syncDrainForState(NotificationsState state) {
    if (!state.hasActiveNotification) {
      _trackedRevision = null;
      _hovered = false;
      _drainController.stop();
      return;
    }
    if (_trackedRevision == state.revision) {
      return;
    }
    _trackedRevision = state.revision;
    _drainController.value = 0;
    if (!_hovered && widget.autoDismissDuration > Duration.zero) {
      _drainController.forward(from: 0);
    }
  }

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<NotificationsBloc, NotificationsState>(
      listenWhen: (NotificationsState previous, NotificationsState current) =>
          (current.revision > previous.revision &&
              current.hasActiveNotification) ||
          (previous.hasActiveNotification && !current.hasActiveNotification),
      listener: (BuildContext context, NotificationsState state) {
        if (state.hasActiveNotification) {
          widget.onNewNotificationCallback?.call();
        } else {
          widget.onDismissPressed?.call();
        }
      },
      builder: (BuildContext context, NotificationsState state) {
        _syncDrainForState(state);
        final WalletNotification? notification = state.activeNotification;
        if (notification == null) {
          return const SizedBox.shrink();
        }

        final SyriusThemeTokens tokens = context.syriusTheme;
        final (IconData iconData, Color iconColor, Color barColor) =
            _resolveVisuals(tokens, notification);
        final String details = (notification.details ?? '').trim();
        final bool showDetails =
            details.isNotEmpty && details != (notification.title ?? '').trim();
        final bool showSeeMore =
            kCurrentPage != Tabs.lock && widget.onSeeMorePressed != null;

        final Widget card = MouseRegion(
          onEnter: (_) {
            _hovered = true;
            _drainController.stop();
          },
          onExit: (_) {
            _hovered = false;
            if (_trackedRevision != null &&
                _drainController.status != AnimationStatus.completed &&
                widget.autoDismissDuration > Duration.zero) {
              _drainController.forward();
            }
          },
          child: SyriusGlassCard(
            borderRadius: 10,
            blurSigma: 12,
            padding: const EdgeInsets.fromLTRB(14, 12, 12, 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: Icon(iconData, size: 16, color: iconColor),
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Text(
                        notification.title ?? '',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: tokens.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    InkWell(
                      borderRadius: BorderRadius.circular(6),
                      onTap: () =>
                          _dismissNotification(context, state.revision),
                      child: Padding(
                        padding: const EdgeInsets.all(2),
                        child: Icon(
                          Icons.close,
                          size: 14,
                          color: tokens.textMuted,
                        ),
                      ),
                    ),
                  ],
                ),
                if (showDetails) ...<Widget>[
                  const SizedBox(height: 4),
                  Text(
                    details,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: tokens.textSecondary,
                    ),
                  ),
                ],
                const SizedBox(height: 7),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: <Widget>[
                    if (showSeeMore) ...<Widget>[
                      InkWell(
                        borderRadius: BorderRadius.circular(4),
                        onTap: () =>
                            _navigateToNotification(context, state.revision),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 2,
                          ),
                          child: Text(
                            context.l10n.seeMore,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                              color: iconColor,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                    ],
                    InkWell(
                      borderRadius: BorderRadius.circular(4),
                      onTap: () =>
                          _dismissNotification(context, state.revision),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 2,
                        ),
                        child: Text(
                          context.l10n.dismiss,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: tokens.textMuted,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 7),
                Container(
                  height: 3,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: tokens.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                  child: AnimatedBuilder(
                    animation: _drainController,
                    builder: (_, _) {
                      final double remaining = (1 - _drainController.value)
                          .clamp(0.0, 1.0);
                      return FractionallySizedBox(
                        alignment: Alignment.centerLeft,
                        widthFactor: remaining,
                        child: ColoredBox(color: barColor),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );

        return Padding(
          padding: EdgeInsets.only(bottom: widget.floating ? 0 : 10),
          child: widget.floating ? SizedBox(width: 312, child: card) : card,
        );
      },
    );
  }

  (IconData, Color, Color) _resolveVisuals(
    SyriusThemeTokens tokens,
    WalletNotification notification,
  ) {
    final String titleLower = (notification.title ?? '').toLowerCase();
    if (titleLower.startsWith('zap')) {
      return (Icons.bolt_rounded, tokens.pinkInk, tokens.pinkBrand);
    }
    return switch (notification.type) {
      NotificationType.error => (
        Icons.warning_amber_rounded,
        tokens.error,
        tokens.error,
      ),
      NotificationType.paymentReceived => (
        Icons.arrow_downward_rounded,
        tokens.znnInk,
        tokens.znnBrand,
      ),
      NotificationType.paymentSent => (
        Icons.check_rounded,
        tokens.znnInk,
        tokens.znnBrand,
      ),
      NotificationType.rewardReceived => (
        Icons.toll_outlined,
        tokens.znnInk,
        tokens.znnBrand,
      ),
      NotificationType.generatingPlasma => (
        Icons.bolt_rounded,
        tokens.qsrInk,
        tokens.qsrBlue,
      ),
      NotificationType.confirm => (
        Icons.link_rounded,
        tokens.warning,
        tokens.warning,
      ),
      NotificationType.stakingDeactivated => (
        Icons.warning_amber_rounded,
        tokens.warning,
        tokens.warning,
      ),
      _ => (Icons.check_circle_outline_rounded, tokens.znnInk, tokens.znnBrand),
    };
  }

  void _navigateToNotification(BuildContext context, int revision) {
    if (kCurrentPage != Tabs.lock) {
      if (widget.popBeforeSeeMoreIsPressed) {
        Navigator.popUntil(
          context,
          ModalRoute.withName(MainAppContainer.route),
        );
      }
      _dismissNotification(context, revision);
      widget.onSeeMorePressed?.call();
    }
  }

  void _dismissNotification(BuildContext context, int revision) {
    context.read<NotificationsBloc>().add(
      NotificationDismissed(revision: revision),
    );
  }
}
