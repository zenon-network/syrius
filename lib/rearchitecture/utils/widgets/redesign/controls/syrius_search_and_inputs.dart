import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/extensions/buildcontext_extension.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/theming/syrius_theme_tokens.dart';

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
