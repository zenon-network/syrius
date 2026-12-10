import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/extensions/buildcontext_extension.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/theming/syrius_theme_tokens.dart';

/// Option definition for [SyriusPopupMenuButton] and [showSyriusPopupMenu].
class SyriusPopupMenuOption<T> {
  /// Creates a [SyriusPopupMenuOption].
  const SyriusPopupMenuOption({
    required this.value,
    required this.label,
    this.icon,
    this.trailing,
    this.selected = false,
    this.destructive = false,
  });

  /// Value returned when selected.
  final T value;

  /// Primary menu item text.
  final String label;

  /// Optional leading icon.
  final IconData? icon;

  /// Optional right-aligned metadata (e.g. shortened address).
  final String? trailing;

  /// Highlights the row with `--card3` ([SyriusThemeTokens.surfaceLevel3]).
  final bool selected;

  /// Styles the option using destructive error color.
  final bool destructive;
}

/// Theme-clean popup menu button matching `.sortmenu` in
/// `syrius-redesign.html`.
class SyriusPopupMenuButton<T> extends StatelessWidget {
  /// Creates a [SyriusPopupMenuButton].
  const SyriusPopupMenuButton({
    required this.options,
    required this.onSelected,
    required this.child,
    this.enabled = true,
    this.tooltip,
    this.offset = const Offset(0, 6),
    super.key,
  });

  /// Ordered menu options.
  final List<SyriusPopupMenuOption<T>> options;

  /// Callback invoked when an option is chosen.
  final ValueChanged<T> onSelected;

  /// Trigger widget.
  final Widget child;

  /// Whether the popup menu can be opened.
  final bool enabled;

  /// Optional tooltip on the trigger.
  final String? tooltip;

  /// Anchor offset relative to the trigger.
  final Offset offset;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return PopupMenuButton<T>(
      enabled: enabled,
      tooltip: tooltip ?? '',
      offset: offset,
      position: PopupMenuPosition.under,
      color: tokens.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 10,
      padding: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: tokens.border),
      ),
      onSelected: onSelected,
      itemBuilder: (_) => options.map((SyriusPopupMenuOption<T> opt) {
        final Color fg = opt.destructive
            ? tokens.error
            : opt.selected
            ? tokens.textPrimary
            : tokens.textSecondary;
        return PopupMenuItem<T>(
          value: opt.value,
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: opt.selected ? tokens.surfaceLevel3 : Colors.transparent,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(
              children: <Widget>[
                if (opt.icon != null) ...<Widget>[
                  Icon(opt.icon, size: 15, color: fg),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: Text(
                    opt.label,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: opt.selected
                          ? FontWeight.w500
                          : FontWeight.w400,
                      color: fg,
                    ),
                  ),
                ),
                if (opt.trailing != null) ...<Widget>[
                  const SizedBox(width: 10),
                  Text(
                    opt.trailing!,
                    style: tokens.monoStyle(
                      fontSize: 11.5,
                      color: tokens.textMuted,
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      }).toList(),
      child: child,
    );
  }
}

/// Imperatively displays a theme-clean popup menu at [position] matching
/// `.sortmenu` in `syrius-redesign.html`.
Future<T?> showSyriusPopupMenu<T>({
  required BuildContext context,
  required RelativeRect position,
  required List<SyriusPopupMenuOption<T>> options,
}) {
  final SyriusThemeTokens tokens = context.syriusTheme;
  return showMenu<T>(
    context: context,
    position: position,
    color: tokens.surface,
    surfaceTintColor: Colors.transparent,
    elevation: 10,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(8),
      side: BorderSide(color: tokens.border),
    ),
    items: options.map((SyriusPopupMenuOption<T> opt) {
      final Color fg = opt.destructive
          ? tokens.error
          : opt.selected
          ? tokens.textPrimary
          : tokens.textSecondary;
      return PopupMenuItem<T>(
        value: opt.value,
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: opt.selected ? tokens.surfaceLevel3 : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            children: <Widget>[
              if (opt.icon != null) ...<Widget>[
                Icon(opt.icon, size: 15, color: fg),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Text(
                  opt.label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: opt.selected
                        ? FontWeight.w500
                        : FontWeight.w400,
                    color: fg,
                  ),
                ),
              ),
              if (opt.trailing != null) ...<Widget>[
                const SizedBox(width: 10),
                Text(
                  opt.trailing!,
                  style: tokens.monoStyle(
                    fontSize: 11.5,
                    color: tokens.textMuted,
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }).toList(),
  );
}
