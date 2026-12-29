import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:zenon_syrius_wallet_flutter/main.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/notifications/notifications.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';

/// Opens the mobile notifications history sheet reusing
/// [SyriusNotificationDrawer] inside a safe-area modal bottom sheet.
Future<void> showMobileNotificationsSheet({
  required BuildContext context,
  VoidCallback? onOpenAppsSettings,
  NotificationsRepository? repository,
  NotificationsListBloc? notificationsListBloc,
}) {
  final SyriusThemeTokens tokens = context.syriusTheme;
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: tokens.surface,
    shape: RoundedRectangleBorder(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
      side: BorderSide(color: tokens.border),
    ),
    builder: (BuildContext sheetContext) {
      return SizedBox(
        height: MediaQuery.sizeOf(sheetContext).height * 0.82,
        child: SafeArea(
          top: false,
          child: SyriusNotificationDrawer(
            key: const Key('mobile_notifications_sheet'),
            isBottomSheet: true,
            repository: repository,
            notificationsListBloc: notificationsListBloc,
            onClose: () => Navigator.of(sheetContext).pop(),
            onOpenAppsSettings: onOpenAppsSettings == null
                ? null
                : () {
                    Navigator.of(sheetContext).pop();
                    onOpenAppsSettings();
                  },
          ),
        ),
      );
    },
  );
}

/// Overlays the active [NotificationsBloc] toast banner at the top of a mobile
/// screen so `NotificationUtils.sendNotificationError` and
/// `NotificationsBloc.addNotification` alerts are always visible on phone
/// viewports.
///
/// Only renders while [TickerMode.valuesOf] reports enabled tickers so
/// occluded routes beneath a pushed screen do not duplicate timers or stacked
/// banners.
class MobileNotificationOverlay extends StatelessWidget {
  /// Creates a [MobileNotificationOverlay].
  const MobileNotificationOverlay({
    required this.child,
    this.onSeeMorePressed,
    this.topInset = 8,
    super.key,
  });

  /// Main screen body rendered beneath the notification overlay.
  final Widget child;

  /// Optional callback invoked when the user taps "See more" on the active
  /// toast banner.
  final VoidCallback? onSeeMorePressed;

  /// Vertical offset from the top of the overlay stack.
  final double topInset;

  bool _hasNotificationsBloc(BuildContext context) {
    try {
      BlocProvider.of<NotificationsBloc>(context);
      return true;
    } on Object {
      return sl.isRegistered<NotificationsBloc>();
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool showBanner =
        TickerMode.valuesOf(context).enabled && _hasNotificationsBloc(context);
    return Stack(
      children: <Widget>[
        Positioned.fill(child: child),
        if (showBanner)
          Positioned(
            top: topInset,
            left: 12,
            right: 12,
            child: NotificationWidget(
              key: const Key('mobile_notification_banner'),
              popBeforeSeeMoreIsPressed: false,
              onSeeMorePressed: onSeeMorePressed,
            ),
          ),
      ],
    );
  }
}
