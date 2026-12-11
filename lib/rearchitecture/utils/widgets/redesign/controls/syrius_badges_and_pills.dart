import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/extensions/buildcontext_extension.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/theming/syrius_theme_tokens.dart';

/// Semantic tone for [SyriusStatusBadge].
enum SyriusBadgeTone {
  /// Neutral gray pill.
  neutral,

  /// Green positive / active / unlocked pill.
  success,

  /// Blue countdown / momentum / waiting pill.
  info,

  /// Amber warning / needs vote pill.
  warning,

  /// Red down / error / failed pill.
  error,

  /// Magenta release version pill.
  release,
}

/// Compact pill status badge used across tables, headers, and settings.
class SyriusStatusBadge extends StatelessWidget {
  /// Creates a [SyriusStatusBadge].
  const SyriusStatusBadge({
    required this.label,
    this.tone = SyriusBadgeTone.neutral,
    this.icon,
    this.leadingDot = false,
    super.key,
  });

  /// Short status label text.
  final String label;

  /// Semantic visual tone.
  final SyriusBadgeTone tone;

  /// Optional leading icon inside the pill.
  final IconData? icon;

  /// Shows a compact circular status dot before [label].
  final bool leadingDot;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final (Color bg, Color fg, Color? borderColor) = switch (tone) {
      SyriusBadgeTone.neutral => (
        Colors.transparent,
        tokens.textSecondary,
        tokens.border,
      ),
      SyriusBadgeTone.success => (
        tokens.successSurface,
        tokens.successForeground,
        null,
      ),
      SyriusBadgeTone.info => (tokens.infoSurface, tokens.infoForeground, null),
      SyriusBadgeTone.warning => (tokens.warningSurface, tokens.warning, null),
      SyriusBadgeTone.error => (tokens.errorSurface, tokens.error, null),
      SyriusBadgeTone.release => (
        tokens.releaseSurface,
        tokens.releaseForeground,
        null,
      ),
    };

    return Container(
      height: 26,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: borderColor != null ? Border.all(color: borderColor) : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (leadingDot) ...<Widget>[
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(color: fg, shape: BoxShape.circle),
            ),
            const SizedBox(width: 6),
          ],
          if (icon != null) ...<Widget>[
            Icon(icon, size: 12.5, color: fg),
            const SizedBox(width: 5),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: fg,
                fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Circular token avatar badge (`Z` green, `Q` blue, or initial for ZTS).
class SyriusTokenAvatar extends StatelessWidget {
  /// Creates a [SyriusTokenAvatar].
  const SyriusTokenAvatar({
    required this.symbol,
    this.color,
    this.size = 26,
    super.key,
  });

  /// Token symbol whose first character is displayed.
  final String symbol;

  /// Optional explicit circle color.
  final Color? color;

  /// Diameter in logical pixels.
  final double size;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final String upper = symbol.trim().toUpperCase();
    final Color bg =
        color ??
        switch (upper) {
          'ZNN' => tokens.znnBrand,
          'QSR' => tokens.qsrBlue,
          _ => tokens.ztsMagenta,
        };
    final String initial = upper.isNotEmpty ? upper[0] : '?';
    final bool darkText = upper == 'ZNN';

    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
      child: Text(
        initial,
        style: tokens.monoStyle(
          fontSize: size * 0.44,
          fontWeight: FontWeight.w700,
          color: darkText ? tokens.onZnn : Colors.white,
        ),
      ),
    );
  }
}
