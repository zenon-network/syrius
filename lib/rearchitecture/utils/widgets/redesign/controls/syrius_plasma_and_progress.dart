import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/extensions/buildcontext_extension.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/theming/syrius_theme_tokens.dart';

/// Sleek horizontal plasma fill bar matching the Home and Plasma screens,
/// with an optional animated flowing shimmer while PoW plasma is generating
/// (`.meter` / `.meter.flow`).
class SyriusPlasmaBar extends StatefulWidget {
  /// Creates a [SyriusPlasmaBar].
  const SyriusPlasmaBar({
    required this.progress,
    this.width,
    this.height = 6,
    this.flowing = false,
    super.key,
  });

  /// Normalized plasma fraction between `0.0` and `1.0`.
  final double progress;

  /// Optional explicit bar width.
  final double? width;

  /// Bar thickness in logical pixels.
  final double height;

  /// Animates a flowing blue shimmer across the fill while PoW is active.
  final bool flowing;

  @override
  State<SyriusPlasmaBar> createState() => _SyriusPlasmaBarState();
}

class _SyriusPlasmaBarState extends State<SyriusPlasmaBar>
    with SingleTickerProviderStateMixin {
  AnimationController? _flowController;

  void _syncAnimation() {
    final bool shouldFlow =
        widget.flowing &&
        !MediaQuery.disableAnimationsOf(context) &&
        WidgetsBinding.instance is WidgetsFlutterBinding;
    if (shouldFlow && _flowController == null) {
      _flowController = AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 1600),
      )..repeat();
    } else if (!shouldFlow && _flowController != null) {
      _flowController!.dispose();
      _flowController = null;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAnimation();
  }

  @override
  void didUpdateWidget(covariant SyriusPlasmaBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.flowing != widget.flowing) {
      _syncAnimation();
    }
  }

  @override
  void dispose() {
    _flowController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final double clamped = widget.progress.clamp(0.0, 1.0);

    Widget buildFill(double shift) {
      return Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          color: widget.flowing ? null : tokens.qsrBlue,
          gradient: widget.flowing
              ? LinearGradient(
                  begin: Alignment(-1.5 + shift * 3.0, 0),
                  end: Alignment(0.5 + shift * 3.0, 0),
                  colors: <Color>[
                    tokens.qsrBlue,
                    tokens.qsrInk,
                    tokens.qsrBlue,
                    const Color(0xFF3D87FF),
                  ],
                  stops: const <double>[0, 0.4, 0.65, 1],
                )
              : null,
        ),
      );
    }

    return Container(
      width: widget.width,
      height: widget.height,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: tokens.border,
        borderRadius: BorderRadius.circular(999),
      ),
      child: FractionallySizedBox(
        alignment: Alignment.centerLeft,
        widthFactor: clamped,
        child: _flowController != null
            ? AnimatedBuilder(
                animation: _flowController!,
                builder: (_, _) => buildFill(_flowController!.value),
              )
            : buildFill(0),
      ),
    );
  }
}

/// Three-segment horizontal yes / no / abstain vote bar matching `.votes`
/// in Accelerator-Z project and phase rows (Screens 28–29).
class SyriusVoteBreakdownBar extends StatelessWidget {
  /// Creates a [SyriusVoteBreakdownBar].
  const SyriusVoteBreakdownBar({
    required this.yesCount,
    required this.noCount,
    required this.abstainCount,
    this.width = 140,
    this.height = 6,
    this.showCounts = false,
    super.key,
  });

  /// Number of Yes votes.
  final int yesCount;

  /// Number of No votes.
  final int noCount;

  /// Number of Abstain votes.
  final int abstainCount;

  /// Width of the horizontal bar in logical pixels.
  final double width;

  /// Height of the horizontal bar in logical pixels.
  final double height;

  /// Displays compact `Y / N / A` tabular counts below the bar when true.
  final bool showCounts;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final int y = yesCount < 0 ? 0 : yesCount;
    final int n = noCount < 0 ? 0 : noCount;
    final int a = abstainCount < 0 ? 0 : abstainCount;
    final int total = y + n + a;

    final Widget bar = Container(
      width: width,
      height: height,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: tokens.border,
        borderRadius: BorderRadius.circular(height / 2),
      ),
      child: total == 0
          ? const SizedBox.shrink()
          : Row(
              // The segments have no child, so they need the bar's height.
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                if (y > 0)
                  Expanded(
                    flex: y,
                    child: ColoredBox(color: tokens.znnBrand),
                  ),
                if (n > 0)
                  Expanded(
                    flex: n,
                    child: ColoredBox(color: tokens.error),
                  ),
                if (a > 0)
                  Expanded(
                    flex: a,
                    child: ColoredBox(color: tokens.textMuted),
                  ),
              ],
            ),
    );

    if (!showCounts) {
      return bar;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        bar,
        const SizedBox(height: 5),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              '$y',
              style: tokens.monoStyle(fontSize: 11.5, color: tokens.znnInk),
            ),
            Text(
              ' · ',
              style: tokens.monoStyle(fontSize: 11.5, color: tokens.textMuted),
            ),
            Text(
              '$n',
              style: tokens.monoStyle(fontSize: 11.5, color: tokens.error),
            ),
            Text(
              ' · ',
              style: tokens.monoStyle(fontSize: 11.5, color: tokens.textMuted),
            ),
            Text(
              '$a',
              style: tokens.monoStyle(fontSize: 11.5, color: tokens.textMuted),
            ),
          ],
        ),
      ],
    );
  }
}

/// Responsive segmented horizontal progress bar for compact viewports that
/// conveys onboarding step progress without overflowing narrow phone widths.
class CompactStepProgressBar extends StatelessWidget {
  /// Creates a [CompactStepProgressBar].
  const CompactStepProgressBar({
    required this.currentLevel,
    this.numLevels = 5,
    super.key,
  });

  /// Number of completed or active segments to highlight (1-based).
  final int currentLevel;

  /// Total number of segments rendered.
  final int numLevels;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final List<Widget> children = <Widget>[];
    for (int i = 0; i < numLevels; i++) {
      if (i > 0) {
        children.add(const SizedBox(width: 8));
      }
      final bool isActive = currentLevel >= i + 1;
      children.add(
        Expanded(
          child: Container(
            height: 5,
            decoration: BoxDecoration(
              color: isActive ? tokens.znnBrand : tokens.border,
              borderRadius: BorderRadius.circular(999),
            ),
          ),
        ),
      );
    }
    return Row(children: children);
  }
}

/// Horizontal numbered step progress indicator stretching full width across
/// Onboarding cards (Screens 44–46, `.steps`).
class SyriusHorizontalStepper extends StatelessWidget {
  /// Creates a [SyriusHorizontalStepper].
  const SyriusHorizontalStepper({
    required this.steps,
    required this.currentStep,
    super.key,
  });

  /// Ordered step labels (e.g. `['Seed', 'Confirm', 'Password', 'Ready']`).
  final List<String> steps;

  /// Zero-based active step index. Steps `< currentStep` render as completed;
  /// when `currentStep >= steps.length`, all steps render completed.
  final int currentStep;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.sizeOf(context).width < 700 ||
        platformCapabilities.isMobile) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: CompactStepProgressBar(
          currentLevel: currentStep + 1,
          numLevels: steps.length,
        ),
      );
    }
    final SyriusThemeTokens tokens = context.syriusTheme;
    final List<Widget> children = <Widget>[];
    for (int i = 0; i < steps.length; i++) {
      final bool completed = i < currentStep;
      final bool active = i == currentStep;
      children.add(
        Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: 22,
              height: 22,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: completed ? tokens.znnBrand : Colors.transparent,
                border: Border.all(
                  color: completed || active ? tokens.znnBrand : tokens.border,
                  width: 1.5,
                ),
              ),
              child: completed
                  ? Icon(
                      Icons.check,
                      size: 13,
                      color: tokens.gradientButtonForeground,
                    )
                  : Text(
                      '${i + 1}',
                      style: tokens.monoStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                        color: active ? tokens.znnInk : tokens.textMuted,
                      ),
                    ),
            ),
            const SizedBox(width: 6),
            Text(
              steps[i],
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: active ? FontWeight.w500 : FontWeight.w400,
                color: active ? tokens.textPrimary : tokens.textMuted,
              ),
            ),
          ],
        ),
      );
      if (i < steps.length - 1) {
        children.add(
          Expanded(
            child: Container(
              height: 1,
              margin: const EdgeInsets.symmetric(horizontal: 6),
              color: completed
                  ? tokens.znnBrand.withValues(alpha: 0.45)
                  : tokens.border,
            ),
          ),
        );
      }
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: children),
    );
  }
}

/// Vertical step rail used on split-pane creation flows (Spawn Pillar,
/// Spawn Sentinel, Create Token, Accelerator flows).
class SyriusVerticalStepRail extends StatelessWidget {
  /// Creates a [SyriusVerticalStepRail].
  const SyriusVerticalStepRail({
    required this.steps,
    required this.currentStep,
    this.summaryRows = const <Widget>[],
    this.footer,
    super.key,
  });

  /// Step titles.
  final List<String> steps;

  /// Zero-based active step index (or `steps.length` when all complete).
  final int currentStep;

  /// Optional key-value summary widgets displayed below a hairline divider.
  final List<Widget> summaryRows;

  /// Optional footer card (e.g. token preview).
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        for (int i = 0; i < steps.length; i++) ...<Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 22,
                height: 22,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: i < currentStep ? tokens.znnBrand : Colors.transparent,
                  border: Border.all(
                    color: i <= currentStep ? tokens.znnBrand : tokens.border,
                    width: 1.5,
                  ),
                ),
                child: i < currentStep
                    ? Icon(
                        Icons.check,
                        size: 13,
                        color: tokens.gradientButtonForeground,
                      )
                    : Text(
                        '${i + 1}',
                        style: tokens.monoStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: i == currentStep
                              ? tokens.znnInk
                              : tokens.textMuted,
                        ),
                      ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  steps[i],
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: i == currentStep
                        ? FontWeight.w600
                        : FontWeight.w400,
                    color: i == currentStep
                        ? tokens.textPrimary
                        : tokens.textMuted,
                  ),
                ),
              ),
            ],
          ),
          if (i < steps.length - 1) const SizedBox(height: 16),
        ],
        if (summaryRows.isNotEmpty) ...<Widget>[
          const SizedBox(height: 20),
          Divider(height: 1, color: tokens.border),
          const SizedBox(height: 16),
          ...summaryRows,
        ],
        if (footer != null) ...<Widget>[const SizedBox(height: 16), footer!],
      ],
    );
  }
}

/// Reusable two-column split-pane stepper scaffold matching Screen 19 / 25:
/// a 300 px left summary rail + hairline vertical divider + right shared-axis
/// animated step content pane.
class SyriusSplitStepperScaffold extends StatelessWidget {
  /// Creates a [SyriusSplitStepperScaffold].
  const SyriusSplitStepperScaffold({
    required this.steps,
    required this.currentStep,
    required this.stepContent,
    this.summaryRows = const <Widget>[],
    this.railFooter,
    this.actions = const <Widget>[],
    this.railWidth = 300,
    this.contentPadding = const EdgeInsets.all(24),
    super.key,
  });

  /// Ordered step titles rendered in the left [SyriusVerticalStepRail].
  final List<String> steps;

  /// Zero-based active step index (or `steps.length` when completed).
  final int currentStep;

  /// Active step body rendered in the right pane.
  final Widget stepContent;

  /// Optional cost/parameter summary rows below the steps in the left rail.
  final List<Widget> summaryRows;

  /// Optional footer widget in the left rail (e.g. token coin preview).
  final Widget? railFooter;

  /// Optional footer action row pinned at the bottom of the right pane.
  final List<Widget> actions;

  /// Width of the left summary rail (defaults to `300`).
  final double railWidth;

  /// Inner padding around [stepContent].
  final EdgeInsetsGeometry contentPadding;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        SizedBox(
          width: railWidth,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: SyriusVerticalStepRail(
              steps: steps,
              currentStep: currentStep,
              summaryRows: summaryRows,
              footer: railFooter,
            ),
          ),
        ),
        VerticalDivider(width: 1, thickness: 1, color: tokens.border),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Expanded(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 260),
                  switchInCurve: const Cubic(0.2, 0.8, 0.2, 1),
                  switchOutCurve: Curves.easeOut,
                  transitionBuilder:
                      (Widget child, Animation<double> animation) {
                        final Animation<Offset> slide = Tween<Offset>(
                          begin: const Offset(0.03, 0),
                          end: Offset.zero,
                        ).animate(animation);
                        return FadeTransition(
                          opacity: animation,
                          child: SlideTransition(position: slide, child: child),
                        );
                      },
                  child: KeyedSubtree(
                    key: ValueKey<int>(currentStep),
                    child: SingleChildScrollView(
                      padding: contentPadding,
                      child: stepContent,
                    ),
                  ),
                ),
              ),
              if (actions.isNotEmpty) ...<Widget>[
                Divider(height: 1, color: tokens.border),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 14,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: <Widget>[
                      for (int i = 0; i < actions.length; i++) ...<Widget>[
                        if (i > 0) const SizedBox(width: 10),
                        actions[i],
                      ],
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// Compact horizontal step progress bar displayed above step content on narrow
/// viewports where [SyriusSplitStepperScaffold]'s left rail is collapsed.
class SyriusCompactStepBar extends StatelessWidget {
  /// Creates a [SyriusCompactStepBar].
  const SyriusCompactStepBar({
    required this.steps,
    required this.currentStep,
    this.connectorWidth = 20,
    this.connectorHorizontalMargin = 8,
    super.key,
  });

  /// Ordered step labels.
  final List<String> steps;

  /// Zero-based active step index (or `steps.length` when completed).
  final int currentStep;

  /// Width of the hairline connector between step chips.
  final double connectorWidth;

  /// Horizontal margin on each side of the connector line.
  final double connectorHorizontalMargin;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: tokens.border)),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: <Widget>[
            for (int i = 0; i < steps.length; i++) ...<Widget>[
              if (i > 0)
                Container(
                  width: connectorWidth,
                  height: 1,
                  margin: EdgeInsets.symmetric(
                    horizontal: connectorHorizontalMargin,
                  ),
                  color: i <= currentStep
                      ? tokens.znnGreen.withValues(alpha: 0.45)
                      : tokens.border,
                ),
              _buildChip(tokens, i, steps[i]),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildChip(SyriusThemeTokens tokens, int index, String label) {
    final bool completed = index < currentStep;
    final bool active = index == currentStep;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          width: 20,
          height: 20,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: completed ? tokens.znnGreen : Colors.transparent,
            border: Border.all(
              color: completed || active ? tokens.znnGreen : tokens.border,
              width: 1.4,
            ),
          ),
          child: completed
              ? Icon(
                  Icons.check,
                  size: 12,
                  color: tokens.gradientButtonForeground,
                )
              : Text(
                  '${index + 1}',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: active ? tokens.znnGreen : tokens.textMuted,
                  ),
                ),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: active ? FontWeight.w600 : FontWeight.w400,
            color: active ? tokens.textPrimary : tokens.textMuted,
          ),
        ),
      ],
    );
  }
}
