import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/extensions/buildcontext_extension.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/theming/syrius_theme_tokens.dart';

/// Standard crisp flat card surface matching the Syrius redesign language
/// (`--card`, `--r: 8px`, borderless by default unless [bordered] is set).
class SyriusCard extends StatelessWidget {
  /// Creates a [SyriusCard].
  const SyriusCard({
    required this.child,
    this.padding,
    this.borderRadius = 8,
    this.bordered = false,
    this.backgroundColor,
    this.borderColor,
    this.gradient,
    this.clipBehavior = Clip.antiAlias,
    super.key,
  });

  /// Content displayed inside the card.
  final Widget child;

  /// Optional internal padding around [child].
  final EdgeInsetsGeometry? padding;

  /// Corner radius in logical pixels (defaults to `8`).
  final double borderRadius;

  /// Whether to draw a 1px hairline border around the card.
  final bool bordered;

  /// Optional override for the card surface color.
  final Color? backgroundColor;

  /// Optional override for the hairline border color (implies [bordered]).
  final Color? borderColor;

  /// Optional background gradient (overrides [backgroundColor] when set).
  final Gradient? gradient;

  /// Clipping behavior for rounded corners.
  final Clip clipBehavior;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool showBorder = bordered || borderColor != null;
    return Container(
      clipBehavior: clipBehavior,
      decoration: BoxDecoration(
        color: gradient == null ? (backgroundColor ?? tokens.surface) : null,
        gradient: gradient,
        borderRadius: BorderRadius.circular(borderRadius),
        border: showBorder
            ? Border.all(color: borderColor ?? tokens.border)
            : null,
      ),
      padding: padding,
      child: child,
    );
  }
}

/// Frosted glass card surface (`--glass` + `BackdropFilter` blur + 1px border)
/// used on Lock, Wallet Ready, drawers, modals, and toasts.
class SyriusGlassCard extends StatelessWidget {
  /// Creates a [SyriusGlassCard].
  const SyriusGlassCard({
    required this.child,
    this.padding,
    this.borderRadius = 12,
    this.blurSigma = 10,
    this.backgroundColor,
    this.borderColor,
    this.boxShadow,
    this.clipBehavior = Clip.antiAlias,
    super.key,
  });

  /// Content rendered inside the frosted card.
  final Widget child;

  /// Optional inner padding.
  final EdgeInsetsGeometry? padding;

  /// Corner radius in logical pixels (defaults to `12`).
  final double borderRadius;

  /// Backdrop Gaussian blur sigma in logical pixels.
  final double blurSigma;

  /// Optional fill color override (defaults to
  /// [SyriusThemeTokens.glassSurface]).
  final Color? backgroundColor;

  /// Optional border color override (defaults to [SyriusThemeTokens.border]).
  final Color? borderColor;

  /// Optional custom drop shadow list.
  final List<BoxShadow>? boxShadow;

  /// Clip behavior applied to the glass container.
  final Clip clipBehavior;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool isDark = context.isDarkMode;
    final BorderRadius radius = BorderRadius.circular(borderRadius);

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow:
            boxShadow ??
            <BoxShadow>[
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.38 : 0.14),
                blurRadius: 36,
                offset: const Offset(0, 16),
              ),
            ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        clipBehavior: clipBehavior,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
          child: Container(
            padding: padding,
            decoration: BoxDecoration(
              color: backgroundColor ?? tokens.glassSurface,
              borderRadius: radius,
              border: Border.all(color: borderColor ?? tokens.border),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Top full-width hero banner with a subtle 3-blob drifting green/blue/pink
/// light-field matching `.hero::before` in `syrius-redesign.html`.
class SyriusHeroBanner extends StatefulWidget {
  /// Creates a [SyriusHeroBanner].
  const SyriusHeroBanner({
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
    this.borderRadius = 8,
    this.animate,
    super.key,
  });

  /// Content inside the hero banner.
  final Widget child;

  /// Inner padding around [child].
  final EdgeInsetsGeometry padding;

  /// Corner radius in logical pixels.
  final double borderRadius;

  /// Explicitly enables or disables the slow light-field drift animation.
  /// Defaults to animating in production desktop runs while staying still
  /// when reduced motion is enabled or under headless widget test bindings.
  final bool? animate;

  @override
  State<SyriusHeroBanner> createState() => _SyriusHeroBannerState();
}

class _SyriusHeroBannerState extends State<SyriusHeroBanner>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;

  bool _resolveShouldAnimate(BuildContext context) {
    if (widget.animate != null) {
      return widget.animate!;
    }
    if (MediaQuery.disableAnimationsOf(context)) {
      return false;
    }
    return WidgetsBinding.instance is WidgetsFlutterBinding;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final bool shouldAnimate = _resolveShouldAnimate(context);
    if (shouldAnimate && _controller == null) {
      _controller = AnimationController(
        vsync: this,
        duration: const Duration(seconds: 18),
      )..repeat(reverse: true);
    } else if (!shouldAnimate && _controller != null) {
      _controller!.dispose();
      _controller = null;
    }
  }

  @override
  void didUpdateWidget(covariant SyriusHeroBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animate != widget.animate) {
      final bool shouldAnimate = _resolveShouldAnimate(context);
      if (shouldAnimate && _controller == null) {
        _controller = AnimationController(
          vsync: this,
          duration: const Duration(seconds: 18),
        )..repeat(reverse: true);
      } else if (!shouldAnimate && _controller != null) {
        _controller!.dispose();
        _controller = null;
      }
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool isDark = context.isDarkMode;
    final double greenAlpha = isDark ? 0.24 : 0.20;
    final double blueAlpha = isDark ? 0.24 : 0.18;
    final double pinkAlpha = isDark ? 0.18 : 0.13;

    Widget buildLightField(double t) {
      final double dx = (t - 0.5) * 0.14;
      final double dy = (t - 0.5) * 0.10;
      // Rotate the gradients, not their boxes, so the field always fills the
      // banner to its corners.
      final GradientRotation rotation = GradientRotation(
        t * (6 * math.pi / 180),
      );

      return Stack(
        fit: StackFit.expand,
        children: <Widget>[
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: Alignment(-0.42 + dx, -0.22 + dy),
                radius: 0.85,
                transform: rotation,
                colors: <Color>[
                  tokens.znnBrand.withValues(alpha: greenAlpha),
                  Colors.transparent,
                ],
              ),
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: Alignment(0.44 - dx, 0.22 - dy),
                radius: 0.88,
                transform: rotation,
                colors: <Color>[
                  tokens.qsrBlue.withValues(alpha: blueAlpha),
                  Colors.transparent,
                ],
              ),
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: Alignment(0.0 + dx * 0.6, 0.85 - dy),
                radius: 0.80,
                transform: rotation,
                colors: <Color>[
                  tokens.ztsMagenta.withValues(alpha: pinkAlpha),
                  Colors.transparent,
                ],
              ),
            ),
          ),
        ],
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.borderRadius),
      child: ColoredBox(
        color: tokens.surface,
        child: Stack(
          children: <Widget>[
            Positioned.fill(
              child: RepaintBoundary(
                child: IgnorePointer(
                  child: _controller != null
                      ? AnimatedBuilder(
                          animation: _controller!,
                          builder: (_, _) => buildLightField(
                            Curves.easeInOut.transform(_controller!.value),
                          ),
                        )
                      : buildLightField(0.35),
                ),
              ),
            ),
            RepaintBoundary(
              child: Padding(padding: widget.padding, child: widget.child),
            ),
          ],
        ),
      ),
    );
  }
}

/// Soft ambient multi-corner Zenon glow backdrop used on Lock, Welcome,
/// and Onboarding screens.
class SyriusAmbientBackdrop extends StatelessWidget {
  /// Creates a [SyriusAmbientBackdrop].
  const SyriusAmbientBackdrop({
    required this.child,
    this.showBrandHeader = true,
    this.showTitleBar = true,
    super.key,
  });

  /// Foreground content positioned above the ambient glow.
  final Widget child;

  /// Legacy flag controlling whether the top-left `S Y R I U S` wordmark bar
  /// is rendered.
  final bool showBrandHeader;

  /// Controls whether the single top-left `S Y R I U S` title chrome is shown.
  final bool showTitleBar;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool renderHeader = showBrandHeader && showTitleBar;

    final EdgeInsets safePadding = MediaQuery.paddingOf(context);

    return ColoredBox(
      color: tokens.shellBackground,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(-0.55, -0.35),
                    radius: 0.95,
                    colors: <Color>[tokens.ambientGreen, Colors.transparent],
                  ),
                ),
              ),
            ),
          ),
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(0.18, -0.65),
                    radius: 0.88,
                    colors: <Color>[tokens.ambientViolet, Colors.transparent],
                  ),
                ),
              ),
            ),
          ),
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(0.55, 0.55),
                    radius: 0.98,
                    colors: <Color>[tokens.ambientBlue, Colors.transparent],
                  ),
                ),
              ),
            ),
          ),
          if (renderHeader)
            Positioned(
              top: safePadding.top,
              left: safePadding.left,
              right: safePadding.right,
              height: 32,
              child: IgnorePointer(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'SYRIUS',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        letterSpacing: 4,
                        color: tokens.textMuted,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          child,
        ],
      ),
    );
  }
}

/// Compact vertical label + value metric column used in summary bars.
class SyriusMetricBlock extends StatelessWidget {
  /// Creates a [SyriusMetricBlock].
  const SyriusMetricBlock({
    required this.label,
    required this.value,
    this.valueSuffix,
    this.suffixColor,
    this.secondaryText,
    this.dimValue = false,
    super.key,
  });

  /// Uppercase micro-label rendered above the value.
  final String label;

  /// Primary metric text rendered in tabular monospace.
  final String value;

  /// Optional ticker/unit suffix rendered next to [value].
  final String? valueSuffix;

  /// Color applied to [valueSuffix].
  final Color? suffixColor;

  /// Optional secondary muted annotation (e.g. fiat equivalent or note).
  final String? secondaryText;

  /// Uses muted/secondary color when the metric is zero or inactive.
  final bool dimValue;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(label.toUpperCase(), style: tokens.microLabelStyle()),
        const SizedBox(height: 4),
        Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: <Widget>[
            Text(
              value,
              style: tokens.monoStyle(
                fontSize: 19,
                fontWeight: FontWeight.w500,
                color: dimValue ? tokens.textSecondary : tokens.textPrimary,
              ),
            ),
            if (valueSuffix != null) ...<Widget>[
              const SizedBox(width: 5),
              Text(
                valueSuffix!,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: suffixColor ?? tokens.textSecondary,
                ),
              ),
            ],
            if (secondaryText != null) ...<Widget>[
              const SizedBox(width: 10),
              Text(
                secondaryText!,
                style: tokens.monoStyle(
                  fontSize: 12.5,
                  color: tokens.textMuted,
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

/// Hairline horizontal divider themed with [SyriusThemeTokens.border].
class SyriusDivider extends StatelessWidget {
  /// Creates a [SyriusDivider].
  const SyriusDivider({this.height = 1, super.key});

  /// Total vertical extent of the divider.
  final double height;

  @override
  Widget build(BuildContext context) {
    return Divider(
      height: height,
      thickness: 1,
      color: context.syriusTheme.border,
    );
  }
}
