import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';
import 'package:zenon_syrius_wallet_flutter/platform/platform.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/extensions/buildcontext_extension.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/theming/syrius_theme_tokens.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/widgets/redesign/syrius_lottie.dart';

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

/// Option entry for [SyriusSegmentedControl].
class SyriusSegmentOption<T> {
  /// Creates a [SyriusSegmentOption].
  const SyriusSegmentOption({required this.value, required this.label});

  /// Underlying value associated with this segment.
  final T value;

  /// Display text rendered inside the segment pill.
  final String label;
}

/// Pill-track segmented control with a sliding active thumb matching `.seg`
/// in `syrius-redesign.html` (`--card2` track, `--card3` sliding pill).
class SyriusSegmentedControl<T> extends StatefulWidget {
  /// Creates a [SyriusSegmentedControl].
  const SyriusSegmentedControl({
    required this.options,
    required this.selected,
    required this.onChanged,
    this.compact = false,
    this.enabled = true,
    super.key,
  });

  /// Ordered list of segment options.
  final List<SyriusSegmentOption<T>> options;

  /// Currently active value.
  final T selected;

  /// Callback fired when the user picks a segment.
  final ValueChanged<T> onChanged;

  /// Compact height for dense toolbars and settings rows.
  final bool compact;

  /// Whether user selection is enabled.
  final bool enabled;

  @override
  State<SyriusSegmentedControl<T>> createState() =>
      _SyriusSegmentedControlState<T>();
}

class _SyriusSegmentedControlState<T> extends State<SyriusSegmentedControl<T>> {
  final GlobalKey _rowKey = GlobalKey();
  List<GlobalKey> _itemKeys = <GlobalKey>[];
  double? _thumbLeft;
  double? _thumbWidth;
  double? _thumbHeight;

  @override
  void initState() {
    super.initState();
    _syncKeys();
    _scheduleMeasure();
  }

  @override
  void didUpdateWidget(covariant SyriusSegmentedControl<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.options.length != widget.options.length) {
      _syncKeys();
    }
    if (oldWidget.selected != widget.selected ||
        oldWidget.options.length != widget.options.length ||
        oldWidget.compact != widget.compact) {
      _scheduleMeasure();
    }
  }

  void _syncKeys() {
    _itemKeys = List<GlobalKey>.generate(
      widget.options.length,
      (_) => GlobalKey(),
    );
  }

  void _scheduleMeasure() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      final int activeIndex = widget.options.indexWhere(
        (SyriusSegmentOption<T> opt) => opt.value == widget.selected,
      );
      if (activeIndex < 0 || activeIndex >= _itemKeys.length) {
        return;
      }
      final RenderBox? rowBox =
          _rowKey.currentContext?.findRenderObject() as RenderBox?;
      final RenderBox? itemBox =
          _itemKeys[activeIndex].currentContext?.findRenderObject()
              as RenderBox?;
      if (rowBox == null ||
          itemBox == null ||
          !rowBox.hasSize ||
          !itemBox.hasSize) {
        return;
      }
      final Offset offset = itemBox.localToGlobal(
        Offset.zero,
        ancestor: rowBox,
      );
      if (_thumbLeft != offset.dx ||
          _thumbWidth != itemBox.size.width ||
          _thumbHeight != itemBox.size.height) {
        setState(() {
          _thumbLeft = offset.dx;
          _thumbWidth = itemBox.size.width;
          _thumbHeight = itemBox.size.height;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool hasThumb =
        _thumbLeft != null && _thumbWidth != null && _thumbHeight != null;

    return Opacity(
      opacity: widget.enabled ? 1.0 : 0.6,
      child: Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: tokens.surfaceElevated,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: tokens.border),
        ),
        child: Stack(
          alignment: Alignment.centerLeft,
          children: <Widget>[
            if (hasThumb)
              AnimatedPositioned(
                duration: const Duration(milliseconds: 240),
                curve: const Cubic(0.2, 0.8, 0.2, 1),
                left: _thumbLeft,
                top: 0,
                width: _thumbWidth,
                height: _thumbHeight,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: tokens.surfaceLevel3,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: tokens.border),
                    ),
                  ),
                ),
              ),
            Row(
              key: _rowKey,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                for (int i = 0; i < widget.options.length; i++)
                  _buildSegmentItem(
                    tokens: tokens,
                    option: widget.options[i],
                    itemKey: _itemKeys[i],
                    showStaticActiveBg: !hasThumb,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSegmentItem({
    required SyriusThemeTokens tokens,
    required SyriusSegmentOption<T> option,
    required GlobalKey itemKey,
    required bool showStaticActiveBg,
  }) {
    final bool isActive = option.value == widget.selected;
    return Semantics(
      button: true,
      selected: isActive,
      enabled: widget.enabled,
      child: Material(
        key: itemKey,
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          mouseCursor: widget.enabled
              ? SystemMouseCursors.click
              : SystemMouseCursors.basic,
          onTap: widget.enabled ? () => widget.onChanged(option.value) : null,
          child: Container(
            padding: EdgeInsets.symmetric(
              horizontal: widget.compact ? 11 : 14,
              vertical: widget.compact ? 5 : 5.5,
            ),
            decoration: (showStaticActiveBg && isActive)
                ? BoxDecoration(
                    color: tokens.surfaceLevel3,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: tokens.border),
                  )
                : null,
            child: Text(
              option.label,
              style: TextStyle(
                fontSize: widget.compact ? 12 : 13,
                fontWeight: isActive ? FontWeight.w500 : FontWeight.w400,
                color: isActive ? tokens.textPrimary : tokens.textSecondary,
              ),
            ),
          ),
        ),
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

/// Compact search input styled for table headers (Pillars, Tokens, AZ).
class SyriusSearchField extends StatelessWidget {
  /// Creates a [SyriusSearchField].
  const SyriusSearchField({
    required this.controller,
    required this.hintText,
    required this.onChanged,
    this.width = 220,
    super.key,
  });

  /// Text controller for the search query.
  final TextEditingController controller;

  /// Placeholder hint text.
  final String hintText;

  /// Callback triggered as the user types.
  final ValueChanged<String> onChanged;

  /// Optional width constraint.
  final double width;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return SizedBox(
      width: width,
      height: 34,
      child: ValueListenableBuilder<TextEditingValue>(
        valueListenable: controller,
        builder: (_, TextEditingValue val, _) {
          return TextField(
            controller: controller,
            onChanged: onChanged,
            style: TextStyle(fontSize: 12.5, color: tokens.textPrimary),
            decoration: InputDecoration(
              isDense: true,
              filled: true,
              fillColor: tokens.surfaceElevated,
              hintText: hintText,
              hintStyle: TextStyle(fontSize: 12.5, color: tokens.textMuted),
              prefixIcon: Icon(Icons.search, size: 16, color: tokens.textMuted),
              prefixIconConstraints: const BoxConstraints(
                minWidth: 34,
                minHeight: 34,
              ),
              suffixIcon: val.text.isNotEmpty
                  ? IconButton(
                      padding: EdgeInsets.zero,
                      iconSize: 14,
                      onPressed: () {
                        controller.clear();
                        onChanged('');
                      },
                      icon: Icon(Icons.close, color: tokens.textMuted),
                    )
                  : null,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 8,
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: tokens.border),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: tokens.borderStrong),
              ),
            ),
          );
        },
      ),
    );
  }
}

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
          child: Lottie.asset(
            widget.assetPath,
            controller: _controller,
            fit: widget.fit,
            decoder: syriusDotLottieDecoder,
            backgroundLoading: true,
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

/// Circular radio indicator matching `.radio` / `.radio.on` in
/// `syrius-redesign.html` (16 px ring with inner ZNN green dot).
class SyriusRadioDot extends StatelessWidget {
  /// Creates a [SyriusRadioDot].
  const SyriusRadioDot({
    required this.selected,
    this.size = 16,
    this.onTap,
    super.key,
  });

  /// Whether this radio option is selected.
  final bool selected;

  /// Diameter in logical pixels.
  final double size;

  /// Optional tap handler.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final Widget dot = AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: selected ? tokens.znnBrand : tokens.textMuted,
          width: 2,
        ),
      ),
      child: selected
          ? Container(
              width: size * 0.44,
              height: size * 0.44,
              decoration: BoxDecoration(
                color: tokens.znnBrand,
                shape: BoxShape.circle,
              ),
            )
          : null,
    );

    if (onTap == null) {
      return dot;
    }
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(onTap: onTap, child: dot),
    );
  }
}

/// Rounded-square checkbox matching `.cb` / `.cb.on` in `syrius-redesign.html`.
class SyriusCheckControl extends StatelessWidget {
  /// Creates a [SyriusCheckControl].
  const SyriusCheckControl({
    required this.value,
    required this.onChanged,
    this.size = 16,
    this.label,
    super.key,
  });

  /// Current checked state.
  final bool value;

  /// Callback invoked when toggled, or `null` when disabled.
  final ValueChanged<bool>? onChanged;

  /// Box side length in logical pixels.
  final double size;

  /// Optional inline text label next to the checkbox.
  final String? label;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool enabled = onChanged != null;

    final Widget box = AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: value ? tokens.znnBrand : Colors.transparent,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(
          color: value ? tokens.znnBrand : tokens.textMuted,
          width: 1.5,
        ),
      ),
      child: value
          ? Icon(
              Icons.check_rounded,
              size: size * 0.78,
              color: tokens.gradientButtonForeground,
            )
          : null,
    );

    final Widget content = label == null
        ? box
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              box,
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  label!,
                  style: TextStyle(fontSize: 13, color: tokens.textPrimary),
                ),
              ),
            ],
          );

    return Semantics(
      checked: value,
      enabled: enabled,
      child: Opacity(
        opacity: enabled ? 1.0 : 0.45,
        child: MouseRegion(
          cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: enabled ? () => onChanged!(!value) : null,
            child: content,
          ),
        ),
      ),
    );
  }
}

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

/// Separated [ListView] with scroll-bottom and unfilled-viewport pagination
/// for paginated tables and activity feeds.
class SyriusPaginatedListView extends StatefulWidget {
  /// Creates a [SyriusPaginatedListView].
  const SyriusPaginatedListView({
    required this.itemCount,
    required this.itemBuilder,
    required this.hasReachedMax,
    required this.onLoadMore,
    this.isLoadingMore,
    this.dataIdentity,
    this.hasLoadMoreError = false,
    this.separatorBuilder,
    this.padding = EdgeInsets.zero,
    super.key,
  });

  /// Number of loaded data rows (excluding any bottom loading indicator).
  final int itemCount;

  /// Builds each data row at `index` in `[0, itemCount)`.
  final IndexedWidgetBuilder itemBuilder;

  /// Whether all pages have been fetched.
  final bool hasReachedMax;

  /// Dispatches the next page request when reaching the end of the list.
  final VoidCallback onLoadMore;

  /// Optional in-flight signal from the backing paginated BLoC so failed,
  /// filtered-empty, or discarded page requests reliably release the request
  /// guard when they settle.
  final ValueListenable<bool>? isLoadingMore;

  /// Optional backing data snapshot reference (e.g., `state.data`). Changes in
  /// identity release the request guard even when filtered [itemCount] and
  /// [hasReachedMax] stay unchanged.
  final Object? dataIdentity;

  /// Whether the most recent load-more request failed while keeping already
  /// loaded rows visible. When true, renders an inline retry footer instead of
  /// auto-looping retries.
  final bool hasLoadMoreError;

  /// Optional separator between rows. Defaults to a hairline [Divider].
  final IndexedWidgetBuilder? separatorBuilder;

  /// List padding.
  final EdgeInsetsGeometry padding;

  @override
  State<SyriusPaginatedListView> createState() =>
      _SyriusPaginatedListViewState();
}

class _SyriusPaginatedListViewState extends State<SyriusPaginatedListView> {
  final ScrollController _controller = ScrollController();
  bool _isRequesting = false;
  bool _wasLoadingMore = false;
  bool _dataChangedSinceRequest = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onScroll);
    _wasLoadingMore = widget.isLoadingMore?.value ?? false;
    widget.isLoadingMore?.addListener(_onLoadingMoreChanged);
    _requestIfViewportUnfilled();
  }

  @override
  void didUpdateWidget(covariant SyriusPaginatedListView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isLoadingMore != widget.isLoadingMore) {
      oldWidget.isLoadingMore?.removeListener(_onLoadingMoreChanged);
      _wasLoadingMore = widget.isLoadingMore?.value ?? false;
      widget.isLoadingMore?.addListener(_onLoadingMoreChanged);
    }
    if (widget.hasLoadMoreError && !oldWidget.hasLoadMoreError) {
      _isRequesting = false;
    }
    final bool dataReplaced =
        widget.dataIdentity != null &&
        !identical(oldWidget.dataIdentity, widget.dataIdentity);
    final bool metricsChanged =
        oldWidget.itemCount != widget.itemCount ||
        oldWidget.hasReachedMax != widget.hasReachedMax;
    if (dataReplaced || metricsChanged) {
      _dataChangedSinceRequest = true;
      if (!(widget.isLoadingMore?.value ?? false)) {
        _isRequesting = false;
        _requestIfViewportUnfilled();
      }
    }
  }

  @override
  void dispose() {
    widget.isLoadingMore?.removeListener(_onLoadingMoreChanged);
    _controller.dispose();
    super.dispose();
  }

  void _onLoadingMoreChanged() {
    final bool loading = widget.isLoadingMore?.value ?? false;
    if (_wasLoadingMore && !loading) {
      // Request settled (success, failure, filtered-empty, or discarded).
      _isRequesting = false;
      final bool hadDataProgress = _dataChangedSinceRequest;
      _dataChangedSinceRequest = false;
      if (hadDataProgress) {
        _requestIfViewportUnfilled();
      }
    }
    _wasLoadingMore = loading;
  }

  void _onScroll() {
    if (!_controller.hasClients || widget.hasLoadMoreError) {
      return;
    }
    final ScrollPosition pos = _controller.position;
    if (pos.pixels >= pos.maxScrollExtent - 160) {
      _triggerLoadMore();
    }
  }

  void _requestIfViewportUnfilled() {
    if (widget.hasReachedMax || widget.hasLoadMoreError) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_controller.hasClients || widget.hasLoadMoreError) {
        return;
      }
      if (_controller.position.maxScrollExtent <= 0) {
        _triggerLoadMore();
      }
    });
  }

  void _triggerLoadMore() {
    if (_isRequesting ||
        (widget.isLoadingMore?.value ?? false) ||
        widget.hasReachedMax) {
      return;
    }
    _isRequesting = true;
    _dataChangedSinceRequest = false;
    try {
      widget.onLoadMore();
    } on Object {
      _isRequesting = false;
      rethrow;
    }
  }

  Widget _buildLoadMoreErrorFooter(
    BuildContext context,
    SyriusThemeTokens tokens,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          Icon(Icons.error_outline_rounded, size: 15, color: tokens.error),
          const SizedBox(width: 8),
          Text(
            context.l10n.somethingWentWrong,
            style: TextStyle(fontSize: 12.5, color: tokens.textSecondary),
          ),
          const SizedBox(width: 12),
          OutlinedButton.icon(
            onPressed: _triggerLoadMore,
            icon: const Icon(Icons.refresh_rounded, size: 14),
            label: Text(context.l10n.retry),
            style: OutlinedButton.styleFrom(
              foregroundColor: tokens.textPrimary,
              side: BorderSide(color: tokens.borderStrong),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              minimumSize: const Size(0, 30),
              textStyle: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final int totalCount = widget.itemCount + (widget.hasReachedMax ? 0 : 1);

    return ListView.separated(
      controller: _controller,
      padding: widget.padding,
      itemCount: totalCount,
      separatorBuilder:
          widget.separatorBuilder ??
          (_, _) => Divider(height: 1, color: tokens.border),
      itemBuilder: (BuildContext context, int index) {
        if (index >= widget.itemCount) {
          if (widget.isLoadingMore != null) {
            return ValueListenableBuilder<bool>(
              valueListenable: widget.isLoadingMore!,
              builder: (_, bool loading, _) {
                if (loading) {
                  return const Padding(
                    padding: EdgeInsets.symmetric(vertical: 14),
                    child: Center(
                      child: SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  );
                }
                if (widget.hasLoadMoreError) {
                  return _buildLoadMoreErrorFooter(context, tokens);
                }
                return const SizedBox(height: 16);
              },
            );
          }
          if (widget.hasLoadMoreError) {
            return _buildLoadMoreErrorFooter(context, tokens);
          }
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 14),
            child: Center(
              child: SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          );
        }
        return widget.itemBuilder(context, index);
      },
    );
  }
}
