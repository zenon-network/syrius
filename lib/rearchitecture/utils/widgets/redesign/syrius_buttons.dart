import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/extensions/buildcontext_extension.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/theming/syrius_theme_tokens.dart';

/// Primary pill CTA button using the signature Zenon 3-stop plasma gradient
/// with a subtle diagonal sheen sweep on hover (`.btn.go`).
class SyriusGradientButton extends StatefulWidget {
  /// Creates a [SyriusGradientButton].
  const SyriusGradientButton({
    required this.label,
    required this.onPressed,
    this.icon,
    this.isLoading = false,
    this.expanded = false,
    this.height = 40,
    this.padding = const EdgeInsets.symmetric(horizontal: 20),
    this.fontSize = 13.5,
    super.key,
  });

  /// Text label inside the pill button.
  final String label;

  /// Callback when pressed, or `null` when disabled.
  final VoidCallback? onPressed;

  /// Optional leading icon.
  final IconData? icon;

  /// Displays a compact spinner instead of [label] while true.
  final bool isLoading;

  /// Whether the button expands to fill available horizontal width.
  final bool expanded;

  /// Fixed height of the pill button.
  final double height;

  /// Horizontal inner padding.
  final EdgeInsetsGeometry padding;

  /// Font size of [label].
  final double fontSize;

  @override
  State<SyriusGradientButton> createState() => _SyriusGradientButtonState();
}

class _SyriusGradientButtonState extends State<SyriusGradientButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _sheenController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 600),
  );

  @override
  void dispose() {
    _sheenController.dispose();
    super.dispose();
  }

  void _triggerSheen() {
    if (!mounted || MediaQuery.disableAnimationsOf(context)) {
      return;
    }
    _sheenController.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool enabled = widget.onPressed != null && !widget.isLoading;

    final Widget content = Row(
      mainAxisSize: widget.expanded ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        if (widget.isLoading)
          SizedBox.square(
            dimension: 15,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              valueColor: AlwaysStoppedAnimation<Color>(
                tokens.gradientButtonForeground,
              ),
            ),
          )
        else ...<Widget>[
          if (widget.icon != null) ...<Widget>[
            Icon(widget.icon, size: 16, color: tokens.gradientButtonForeground),
            const SizedBox(width: 7),
          ],
          Flexible(
            child: Text(
              widget.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: widget.fontSize,
                fontWeight: FontWeight.w600,
                color: tokens.gradientButtonForeground,
              ),
            ),
          ),
        ],
      ],
    );

    return Opacity(
      opacity: enabled ? 1.0 : 0.42,
      child: MouseRegion(
        onEnter: enabled ? (_) => _triggerSheen() : null,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: Material(
            color: Colors.transparent,
            child: Stack(
              fit: StackFit.passthrough,
              children: <Widget>[
                Ink(
                  height: widget.height,
                  width: widget.expanded ? double.infinity : null,
                  decoration: BoxDecoration(
                    gradient: tokens.primaryGradient,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: InkWell(
                    onTap: enabled ? widget.onPressed : null,
                    borderRadius: BorderRadius.circular(999),
                    mouseCursor: enabled
                        ? SystemMouseCursors.click
                        : SystemMouseCursors.forbidden,
                    child: Padding(
                      padding: widget.padding,
                      child: Center(
                        widthFactor: widget.expanded ? null : 1,
                        child: content,
                      ),
                    ),
                  ),
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    child: AnimatedBuilder(
                      animation: _sheenController,
                      builder: (BuildContext context, _) {
                        if (!_sheenController.isAnimating) {
                          return const SizedBox.shrink();
                        }
                        final double progress = Curves.easeInOut.transform(
                          _sheenController.value,
                        );
                        return FractionalTranslation(
                          translation: Offset(-1.2 + (2.4 * progress), 0),
                          child: const DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment(-1, -0.2),
                                end: Alignment(1, 0.2),
                                colors: <Color>[
                                  Colors.transparent,
                                  Color(0x59FFFFFF),
                                  Colors.transparent,
                                ],
                                stops: <double>[0.28, 0.50, 0.72],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Secondary neutral pill button used for card actions, table actions,
/// cancel controls, and toggles (`.btn`).
class SyriusPillButton extends StatefulWidget {
  /// Creates a [SyriusPillButton].
  const SyriusPillButton({
    required this.label,
    required this.onPressed,
    this.icon,
    this.trailingIcon,
    this.isLoading = false,
    this.compact = false,
    this.destructive = false,
    this.highlighted = false,
    this.height,
    this.padding,
    super.key,
  });

  /// Button text label.
  final String label;

  /// Callback when pressed, or `null` when disabled.
  final VoidCallback? onPressed;

  /// Optional leading icon.
  final IconData? icon;

  /// Optional trailing icon (e.g. dropdown chevron).
  final IconData? trailingIcon;

  /// Displays a compact loading spinner while true.
  final bool isLoading;

  /// Uses smaller height and horizontal padding for dense table rows.
  final bool compact;

  /// Uses destructive error text styling.
  final bool destructive;

  /// Highlights the border/tint subtly for selected filter chips.
  final bool highlighted;

  /// Optional explicit height override.
  final double? height;

  /// Optional explicit padding override.
  final EdgeInsetsGeometry? padding;

  @override
  State<SyriusPillButton> createState() => _SyriusPillButtonState();
}

class _SyriusPillButtonState extends State<SyriusPillButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool enabled = widget.onPressed != null && !widget.isLoading;
    final double resolvedHeight = widget.height ?? (widget.compact ? 30 : 38);
    final EdgeInsetsGeometry resolvedPadding =
        widget.padding ??
        EdgeInsets.symmetric(horizontal: widget.compact ? 12 : 16);

    final Color fgColor = widget.destructive
        ? tokens.error
        : enabled
        ? tokens.textPrimary
        : tokens.textMuted;

    final Color bgColor = tokens.surfaceElevated;

    final Color borderColor = widget.highlighted
        ? tokens.textMuted
        : (_hovered && enabled)
        ? tokens.textMuted
        : tokens.border;

    return Opacity(
      opacity: enabled ? 1.0 : 0.45,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: Material(
          color: Colors.transparent,
          child: Ink(
            height: resolvedHeight,
            decoration: BoxDecoration(
              color: bgColor,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: borderColor),
            ),
            child: InkWell(
              onTap: enabled ? widget.onPressed : null,
              borderRadius: BorderRadius.circular(999),
              mouseCursor: enabled
                  ? SystemMouseCursors.click
                  : SystemMouseCursors.forbidden,
              child: Padding(
                padding: resolvedPadding,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    if (widget.isLoading)
                      SizedBox.square(
                        dimension: 13,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.8,
                          valueColor: AlwaysStoppedAnimation<Color>(
                            tokens.textPrimary,
                          ),
                        ),
                      )
                    else ...<Widget>[
                      if (widget.icon != null) ...<Widget>[
                        Icon(
                          widget.icon,
                          size: widget.compact ? 13.5 : 15,
                          color: fgColor,
                        ),
                        const SizedBox(width: 6),
                      ],
                      Flexible(
                        child: Text(
                          widget.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: widget.compact ? 12.5 : 13.5,
                            fontWeight: widget.compact
                                ? FontWeight.w500
                                : FontWeight.w600,
                            color: fgColor,
                          ),
                        ),
                      ),
                      if (widget.trailingIcon != null) ...<Widget>[
                        const SizedBox(width: 5),
                        Icon(
                          widget.trailingIcon,
                          size: widget.compact ? 14 : 15,
                          color: tokens.textSecondary,
                        ),
                      ],
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Borderless inline ghost text/icon action button (e.g. `Rewards`,
/// `explorer`, `Disconnect`, `What changed`, `< Back`).
class SyriusGhostButton extends StatefulWidget {
  /// Creates a [SyriusGhostButton].
  const SyriusGhostButton({
    required this.label,
    required this.onPressed,
    this.icon,
    this.color,
    this.fontSize = 12.5,
    super.key,
  });

  /// Button text.
  final String label;

  /// Tap callback.
  final VoidCallback? onPressed;

  /// Optional leading icon.
  final IconData? icon;

  /// Optional foreground color override.
  final Color? color;

  /// Font size for [label].
  final double fontSize;

  @override
  State<SyriusGhostButton> createState() => _SyriusGhostButtonState();
}

class _SyriusGhostButtonState extends State<SyriusGhostButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool enabled = widget.onPressed != null;
    final Color fg =
        widget.color ??
        (_hovered && enabled ? tokens.textPrimary : tokens.textSecondary);

    return Opacity(
      opacity: enabled ? 1.0 : 0.45,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: Material(
          color: Colors.transparent,
          child: Ink(
            decoration: BoxDecoration(
              color: (_hovered && enabled)
                  ? tokens.surfaceElevated
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(999),
            ),
            child: InkWell(
              onTap: widget.onPressed,
              borderRadius: BorderRadius.circular(999),
              mouseCursor: enabled
                  ? SystemMouseCursors.click
                  : SystemMouseCursors.basic,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    if (widget.icon != null) ...<Widget>[
                      Icon(widget.icon, size: widget.fontSize + 1.5, color: fg),
                      const SizedBox(width: 5),
                    ],
                    Flexible(
                      child: Text(
                        widget.label,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: widget.fontSize,
                          fontWeight: FontWeight.w500,
                          color: fg,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
