import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/extensions/buildcontext_extension.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/theming/syrius_theme_tokens.dart';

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
          // The border is painted without adding padding, so the segment keeps
          // the same size once the sliding thumb replaces this background.
          child: DecoratedBox(
            decoration: (showStaticActiveBg && isActive)
                ? BoxDecoration(
                    color: tokens.surfaceLevel3,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: tokens.border),
                  )
                : const BoxDecoration(),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: widget.compact ? 11 : 14,
                vertical: widget.compact ? 5 : 5.5,
              ),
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
      ),
    );
  }
}
