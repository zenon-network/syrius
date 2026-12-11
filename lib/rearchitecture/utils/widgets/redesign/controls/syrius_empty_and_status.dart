import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/extensions/buildcontext_extension.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/theming/syrius_theme_tokens.dart';

/// Centered empty-list state using the classic Zenon no-data animation at
/// 44 px (Screen 15).
class SyriusEmptyState extends StatelessWidget {
  /// Creates a [SyriusEmptyState].
  const SyriusEmptyState({
    required this.message,
    this.subtitle,
    this.compact = false,
    super.key,
  });

  /// Primary muted empty state label (e.g. `None yet`).
  final String message;

  /// Optional secondary explanation.
  final String? subtitle;

  /// Reduces vertical padding and icon size for compact cards.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return Center(
      child: Padding(
        padding: EdgeInsets.symmetric(
          vertical: compact ? 20 : 48,
          horizontal: 16,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            SizedBox.square(
              dimension: compact ? 28 : 44,
              child: Lottie.asset(
                'assets/lottie/ic_anim_no_data.json',
                backgroundLoading: true,
                animate:
                    !MediaQuery.disableAnimationsOf(context) &&
                    WidgetsBinding.instance is WidgetsFlutterBinding,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => Icon(
                  Icons.do_not_disturb_alt_outlined,
                  size: compact ? 24 : 34,
                  color: tokens.znnInk,
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13.5, color: tokens.textSecondary),
            ),
            if (subtitle != null) ...<Widget>[
              const SizedBox(height: 4),
              Text(
                subtitle!,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: tokens.textMuted),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Compact one-line empty strip with a 16 px Zenon no-data Lottie mark
/// matching `NOTES['staking-empty']` ("A one-line empty card carries it at
/// 16 px").
class SyriusInlineEmptyStrip extends StatelessWidget {
  /// Creates a [SyriusInlineEmptyStrip].
  const SyriusInlineEmptyStrip({
    required this.message,
    this.leadingTitle,
    this.trailing,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    super.key,
  });

  /// Muted empty label (e.g. `None yet`).
  final String message;

  /// Optional bold left title (e.g. `Rewards`, `To receive`).
  final String? leadingTitle;

  /// Optional trailing action or chevron widget.
  final Widget? trailing;

  /// Strip inner padding.
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return Padding(
      padding: padding,
      child: Row(
        children: <Widget>[
          if (leadingTitle != null) ...<Widget>[
            Text(
              leadingTitle!,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: tokens.textPrimary,
              ),
            ),
            const Spacer(),
          ],
          SizedBox.square(
            dimension: 16,
            child: Lottie.asset(
              'assets/lottie/ic_anim_no_data.json',
              backgroundLoading: true,
              animate:
                  !MediaQuery.disableAnimationsOf(context) &&
                  WidgetsBinding.instance is WidgetsFlutterBinding,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => Icon(
                Icons.do_not_disturb_alt_outlined,
                size: 14,
                color: tokens.znnInk,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            message,
            style: TextStyle(fontSize: 13, color: tokens.textSecondary),
          ),
          if (leadingTitle == null) const Spacer(),
          if (trailing != null) ...<Widget>[
            const SizedBox(width: 10),
            trailing!,
          ],
        ],
      ),
    );
  }
}
