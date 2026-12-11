import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/extensions/buildcontext_extension.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/theming/syrius_theme_tokens.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/widgets/redesign/syrius_lottie.dart';

/// Lottie wrapper that plays once on mount and holds its final frame,
/// replaying from [replayFrom] on mouse hover when [replayOnHover] is enabled.
class SyriusHoverLottie extends StatefulWidget {
  /// Creates a [SyriusHoverLottie].
  const SyriusHoverLottie({
    required this.assetPath,
    this.width,
    this.height,
    this.fit = BoxFit.contain,
    this.replayOnHover = true,
    this.repeat = false,
    this.replayFrom = 0,
    this.stopAt = 1,
    this.autoPlay = true,
    this.fallbackIcon,
    this.fallbackColor,
    super.key,
  });

  /// Path to the bundled Lottie JSON asset.
  final String assetPath;

  /// Optional explicit width.
  final double? width;

  /// Optional explicit height.
  final double? height;

  /// How to inscribe the animation into its box.
  final BoxFit fit;

  /// Whether hovering with the pointer replays the animation from [replayFrom].
  final bool replayOnHover;

  /// Whether the animation loops continuously.
  final bool repeat;

  /// Normalized start value (`0.0..1.0`) when replaying on hover.
  final double replayFrom;

  /// Normalized final frame fraction (`0.0..1.0`) to hold when finished.
  final double stopAt;

  /// Whether to play automatically when loaded.
  final bool autoPlay;

  /// Optional fallback icon if asset decoding fails.
  final IconData? fallbackIcon;

  /// Optional color for [fallbackIcon].
  final Color? fallbackColor;

  @override
  State<SyriusHoverLottie> createState() => _SyriusHoverLottieState();
}

class _SyriusHoverLottieState extends State<SyriusHoverLottie>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(vsync: this);
  bool _loaded = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onLoaded(LottieComposition composition) {
    _loaded = true;
    _controller.duration = composition.duration;
    final bool disableAnims =
        MediaQuery.disableAnimationsOf(context) ||
        WidgetsBinding.instance is! WidgetsFlutterBinding;
    if (disableAnims || !widget.autoPlay) {
      _controller.value = widget.stopAt.clamp(0.0, 1.0);
      return;
    }
    if (widget.repeat) {
      _controller.repeat();
    } else {
      _controller.animateTo(
        widget.stopAt.clamp(0.0, 1.0),
        duration: composition.duration,
      );
    }
  }

  void _replay() {
    if (!_loaded || !widget.replayOnHover || widget.repeat) {
      return;
    }
    if (MediaQuery.disableAnimationsOf(context)) {
      return;
    }
    _controller
      ..value = widget.replayFrom.clamp(0.0, 1.0)
      ..animateTo(widget.stopAt.clamp(0.0, 1.0));
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return MouseRegion(
      onEnter: widget.replayOnHover ? (_) => _replay() : null,
      child: SizedBox(
        width: widget.width,
        height: widget.height,
        child: RepaintBoundary(
          child: syriusLottieAsset(
            widget.assetPath,
            controller: _controller,
            fit: widget.fit,
            onLoaded: _onLoaded,
            errorBuilder: (_, _, _) => Center(
              child: Icon(
                widget.fallbackIcon ?? Icons.auto_awesome_outlined,
                size: (widget.width ?? widget.height ?? 32) * 0.55,
                color: widget.fallbackColor ?? tokens.znnInk,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
