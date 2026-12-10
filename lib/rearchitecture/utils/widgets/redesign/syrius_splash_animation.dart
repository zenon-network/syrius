import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/theming/syrius_theme_tokens.dart';

/// Pure-Flutter vector splash and brand-well animation for Zenon Syrius.
///
/// Renders an animated dual-coin plasma halo, orbital momentum arcs, geometric
/// Zenon Z-emblem, and optional metallic `S  Y  R  I  U  S` wordmark using
/// lightweight [CustomPaint] and [AnimatedBuilder] primitives — requiring zero
/// raster image decoding and zero Lottie JSON parsing.
class SyriusSplashAnimation extends StatefulWidget {
  /// Creates a [SyriusSplashAnimation].
  const SyriusSplashAnimation({
    this.width,
    this.height,
    this.duration = const Duration(milliseconds: 1400),
    this.progress,
    this.autoPlay = true,
    this.repeat = false,
    this.initialProgress = 0,
    this.showWordmark = false,
    this.compact = false,
    this.brightness,
    this.backgroundColor,
    super.key,
  });

  /// Optional explicit width constraint.
  final double? width;

  /// Optional explicit height constraint.
  final double? height;

  /// Animation duration when using the internal [AnimationController].
  final Duration duration;

  /// Optional external animation progress in `[0.0, 1.0]`.
  ///
  /// When provided, the widget uses [progress] directly and does not allocate
  /// an internal ticker.
  final Animation<double>? progress;

  /// Whether to start the internal animation automatically on mount.
  final bool autoPlay;

  /// Whether the internal animation loops continuously.
  final bool repeat;

  /// Starting progress in `[0.0, 1.0]` used when [progress] is `null` and
  /// [autoPlay] is `false`.
  final double initialProgress;

  /// Whether to render the stylized `S  Y  R  I  U  S` wordmark alongside the
  /// vector emblem (used in the lock screen brand well).
  final bool showWordmark;

  /// Uses compact horizontal proportions suited for header wells (e.g. 86–118px
  /// height) instead of full-window splash layouts.
  final bool compact;

  /// Optional brightness override; defaults to `Theme.of(context).brightness`.
  final Brightness? brightness;

  /// Optional backdrop fill color; defaults to pure black in dark mode and
  /// [SyriusThemeTokens.surface] in light mode.
  final Color? backgroundColor;

  @override
  State<SyriusSplashAnimation> createState() => _SyriusSplashAnimationState();
}

class _SyriusSplashAnimationState extends State<SyriusSplashAnimation>
    with TickerProviderStateMixin {
  AnimationController? _internalController;

  Animation<double> get _effectiveProgress =>
      widget.progress ?? _internalController!;

  @override
  void initState() {
    super.initState();
    _syncController();
  }

  void _syncController() {
    if (widget.progress != null) {
      final AnimationController? existing = _internalController;
      _internalController = null;
      existing?.dispose();
      return;
    }
    final AnimationController controller =
        (_internalController ??= AnimationController(
          vsync: this,
          duration: widget.duration,
          value: widget.initialProgress.clamp(0, 1),
        ))..duration = widget.duration;
    if (widget.autoPlay) {
      if (widget.repeat) {
        if (!controller.isAnimating) {
          controller.repeat();
        }
      } else if (!controller.isAnimating && controller.value < 1) {
        controller.forward();
      }
    } else if (controller.isAnimating) {
      controller.stop();
    }
  }

  @override
  void didUpdateWidget(covariant SyriusSplashAnimation oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.progress != widget.progress ||
        oldWidget.duration != widget.duration ||
        oldWidget.autoPlay != widget.autoPlay ||
        oldWidget.repeat != widget.repeat) {
      _syncController();
    }
  }

  @override
  void dispose() {
    _internalController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Brightness resolvedBrightness = widget.brightness ?? theme.brightness;
    final bool isDark = resolvedBrightness == Brightness.dark;
    final SyriusThemeTokens tokens =
        theme.extension<SyriusThemeTokens>() ??
        (isDark ? SyriusThemeTokens.dark : SyriusThemeTokens.light);
    final Color backdrop =
        widget.backgroundColor ?? (isDark ? Colors.black : tokens.surface);

    return RepaintBoundary(
      child: SizedBox(
        width: widget.width,
        height: widget.height,
        child: ColoredBox(
          color: backdrop,
          child: ClipRect(
            child: LayoutBuilder(
              builder: (BuildContext context, BoxConstraints constraints) {
                final double maxW = constraints.maxWidth.isFinite
                    ? constraints.maxWidth
                    : 320;
                final double maxH = constraints.maxHeight.isFinite
                    ? constraints.maxHeight
                    : 180;
                return AnimatedBuilder(
                  animation: _effectiveProgress,
                  builder: (BuildContext context, Widget? child) {
                    final double t = _effectiveProgress.value.clamp(0, 1);
                    return Stack(
                      fit: StackFit.expand,
                      alignment: Alignment.center,
                      children: <Widget>[
                        CustomPaint(
                          size: Size(maxW, maxH),
                          painter: _SyriusSplashPainter(
                            progress: t,
                            isDark: isDark,
                            compact: widget.compact,
                            showWordmark: widget.showWordmark,
                            znnGreen: isDark
                                ? tokens.znnBrand
                                : tokens.znnGreen,
                            qsrBlue: isDark ? tokens.qsrBrand : tokens.qsrInk,
                            ztsMagenta: tokens.ztsMagenta,
                          ),
                        ),
                        if (widget.showWordmark)
                          _buildWordmarkOverlay(
                            progress: t,
                            isDark: isDark,
                            compact: widget.compact,
                            maxHeight: maxH,
                          ),
                      ],
                    );
                  },
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildWordmarkOverlay({
    required double progress,
    required bool isDark,
    required bool compact,
    required double maxHeight,
  }) {
    final double reveal = Curves.easeOutCubic.transform(
      ((progress - 0.15) / 0.85).clamp(0, 1),
    );
    final double sweep =
        -1.2 + (2.4 * Curves.easeInOutCubic.transform(progress));
    final double fontSize = compact ? (maxHeight * 0.19).clamp(13, 20) : 22;
    final double letterSpacing = compact ? 6.5 : 8.5;

    final List<Color> chromeColors = isDark
        ? const <Color>[
            Color(0xFF9EA6A0),
            Color(0xFFF3F7F4),
            Color(0xFF4FD166),
            Color(0xFFF3F7F4),
            Color(0xFF8C9690),
          ]
        : const <Color>[
            Color(0xFF2B322C),
            Color(0xFF141614),
            Color(0xFF168A35),
            Color(0xFF141614),
            Color(0xFF39423B),
          ];

    return Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Padding(
          padding: EdgeInsets.only(
            left: compact ? 52 : 0,
            top: compact ? 0 : 120,
            right: compact ? 14 : 0,
          ),
          child: Opacity(
            opacity: (0.25 + 0.75 * reveal).clamp(0, 1),
            child: ShaderMask(
              blendMode: BlendMode.srcIn,
              shaderCallback: (Rect bounds) {
                return LinearGradient(
                  begin: Alignment(sweep - 0.75, -0.35),
                  end: Alignment(sweep + 0.75, 0.35),
                  colors: chromeColors,
                  stops: const <double>[0, 0.35, 0.5, 0.65, 1],
                ).createShader(bounds);
              },
              child: Text(
                'S  Y  R  I  U  S',
                maxLines: 1,
                softWrap: false,
                style: TextStyle(
                  fontFamily: 'Space Grotesk',
                  fontFamilyFallback: SyriusThemeTokens.sansFontFallback,
                  fontSize: fontSize,
                  letterSpacing: letterSpacing,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                  decoration: TextDecoration.none,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SyriusSplashPainter extends CustomPainter {
  const _SyriusSplashPainter({
    required this.progress,
    required this.isDark,
    required this.compact,
    required this.showWordmark,
    required this.znnGreen,
    required this.qsrBlue,
    required this.ztsMagenta,
  });

  final double progress;
  final bool isDark;
  final bool compact;
  final bool showWordmark;
  final Color znnGreen;
  final Color qsrBlue;
  final Color ztsMagenta;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) {
      return;
    }

    final double eased = Curves.easeOutCubic.transform(progress);
    final double minDim = math.min(size.width, size.height);
    final double emblemRadius = compact
        ? (minDim * 0.27).clamp(14, 32)
        : (minDim * 0.16).clamp(32, 76);

    final Offset emblemCenter = compact && showWordmark
        ? Offset(
            math.max(emblemRadius + 20, size.width * 0.5 - 118),
            size.height * 0.5,
          )
        : Offset(size.width * 0.5, size.height * 0.5);

    _paintAmbientGlow(canvas, size, emblemCenter, emblemRadius, eased);
    _paintOrbitalRings(canvas, emblemCenter, emblemRadius, eased);
    _paintZenonEmblem(canvas, emblemCenter, emblemRadius, eased);
  }

  void _paintAmbientGlow(
    Canvas canvas,
    Size size,
    Offset center,
    double radius,
    double eased,
  ) {
    final double glowRadius = radius * (2.6 + 0.9 * eased);
    final double alphaScale = isDark ? 1 : 0.65;

    final Paint greenGlow = Paint()
      ..shader = RadialGradient(
        colors: <Color>[
          znnGreen.withValues(alpha: (0.28 * eased) * alphaScale),
          znnGreen.withValues(alpha: (0.08 * eased) * alphaScale),
          Colors.transparent,
        ],
        stops: const <double>[0, 0.45, 1],
      ).createShader(Rect.fromCircle(center: center, radius: glowRadius));
    canvas.drawCircle(center, glowRadius, greenGlow);

    final Offset blueOffset = Offset(
      size.width * 0.72,
      size.height * (compact ? 0.52 : 0.56),
    );
    final double blueRadius = radius * 2.4;
    final Paint blueGlow = Paint()
      ..shader = RadialGradient(
        colors: <Color>[
          qsrBlue.withValues(alpha: (0.18 * eased) * alphaScale),
          Colors.transparent,
        ],
      ).createShader(Rect.fromCircle(center: blueOffset, radius: blueRadius));
    canvas.drawCircle(blueOffset, blueRadius, blueGlow);
  }

  void _paintOrbitalRings(
    Canvas canvas,
    Offset center,
    double radius,
    double eased,
  ) {
    final double outerRadius = radius * 1.42;
    final double innerRadius = radius * 1.18;
    final double ringStroke = math.max(1.1, radius * 0.04);

    // Subtle full perimeter guide ring.
    final Paint guidePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = ringStroke * 0.75
      ..color = (isDark ? Colors.white : Colors.black).withValues(
        alpha: 0.09 * eased,
      );
    canvas.drawCircle(center, outerRadius, guidePaint);

    // Primary ZNN → teal → QSR momentum arc sweeping around the emblem.
    final Rect outerRect = Rect.fromCircle(center: center, radius: outerRadius);
    final double startAngle = -math.pi * 0.75 + (progress * math.pi * 0.65);
    final double sweepAngle = math.pi * 1.45 * eased;
    final Paint outerArcPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = ringStroke * 1.35
      ..strokeCap = StrokeCap.round
      ..shader = SweepGradient(
        transform: GradientRotation(startAngle),
        colors: <Color>[
          znnGreen.withValues(alpha: 0.05),
          znnGreen,
          const Color(0xFF35B7A0),
          qsrBlue,
          znnGreen.withValues(alpha: 0.05),
        ],
        stops: const <double>[0, 0.25, 0.55, 0.85, 1],
      ).createShader(outerRect);
    canvas.drawArc(outerRect, startAngle, sweepAngle, false, outerArcPaint);

    // Counter-rotating secondary orbital arc.
    final Rect innerRect = Rect.fromCircle(center: center, radius: innerRadius);
    final double innerStart = math.pi * 0.25 - (progress * math.pi * 0.45);
    final double innerSweep = math.pi * 0.9 * eased;
    final Paint innerArcPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = ringStroke
      ..strokeCap = StrokeCap.round
      ..color = ztsMagenta.withValues(alpha: (isDark ? 0.45 : 0.35) * eased);
    canvas.drawArc(innerRect, innerStart, innerSweep, false, innerArcPaint);

    // Leading plasma node spark on the outer arc.
    if (eased > 0.05) {
      final double tipAngle = startAngle + sweepAngle;
      final Offset tip = Offset(
        center.dx + outerRadius * math.cos(tipAngle),
        center.dy + outerRadius * math.sin(tipAngle),
      );
      canvas.drawCircle(
        tip,
        math.max(1.8, radius * 0.065),
        Paint()..color = znnGreen.withValues(alpha: 0.95),
      );
    }
  }

  void _paintZenonEmblem(
    Canvas canvas,
    Offset center,
    double radius,
    double eased,
  ) {
    final double scale = 0.86 + 0.14 * eased;
    final double r = radius * scale;

    // Faceted regular hexagon housing the Zenon Z-mark.
    final Path hexPath = Path();
    for (int i = 0; i < 6; i += 1) {
      final double angle = (math.pi / 3) * i - math.pi / 2;
      final double x = center.dx + r * math.cos(angle);
      final double y = center.dy + r * math.sin(angle);
      if (i == 0) {
        hexPath.moveTo(x, y);
      } else {
        hexPath.lineTo(x, y);
      }
    }
    hexPath.close();

    final Rect bounds = Rect.fromCircle(center: center, radius: r);
    final Paint hexFill = Paint()
      ..style = PaintingStyle.fill
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: isDark
            ? const <Color>[Color(0xFF141B16), Color(0xFF0A0D0B)]
            : const <Color>[Color(0xFFFFFFFF), Color(0xFFE9EEEA)],
      ).createShader(bounds);
    canvas.drawPath(hexPath, hexFill);

    final Paint hexStroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.4, r * 0.065)
      ..strokeJoin = StrokeJoin.round
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: <Color>[znnGreen, const Color(0xFF35B7A0), qsrBlue],
      ).createShader(bounds);
    canvas.drawPath(hexPath, hexStroke);

    // Geometric Zenon "Z" core path drawn progressively with progress.
    final double zHalfW = r * 0.38;
    final double zHalfH = r * 0.34;
    final Offset p0 = Offset(center.dx - zHalfW, center.dy - zHalfH);
    final Offset p1 = Offset(center.dx + zHalfW, center.dy - zHalfH);
    final Offset p2 = Offset(center.dx - zHalfW, center.dy + zHalfH);
    final Offset p3 = Offset(center.dx + zHalfW, center.dy + zHalfH);

    final Path zPath = Path()
      ..moveTo(p0.dx, p0.dy)
      ..lineTo(p1.dx, p1.dy)
      ..lineTo(p2.dx, p2.dy)
      ..lineTo(p3.dx, p3.dy);

    final Paint zPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(2, r * 0.135)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: <Color>[
          znnGreen,
          if (isDark) const Color(0xFFE9F8EC) else const Color(0xFF1C9E42),
          qsrBlue,
        ],
        stops: const <double>[0, 0.52, 1],
      ).createShader(bounds);

    final double drawT = Curves.easeInOutCubic.transform(
      (progress / 0.85).clamp(0, 1),
    );
    for (final PathMetric metric in zPath.computeMetrics()) {
      final Path partial = metric.extractPath(0, metric.length * drawT);
      canvas.drawPath(partial, zPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _SyriusSplashPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.isDark != isDark ||
        oldDelegate.compact != compact ||
        oldDelegate.showWordmark != showWordmark ||
        oldDelegate.znnGreen != znnGreen ||
        oldDelegate.qsrBlue != qsrBlue ||
        oldDelegate.ztsMagenta != ztsMagenta;
  }
}
