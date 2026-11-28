import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/extensions/buildcontext_extension.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/theming/syrius_theme_tokens.dart';
import 'package:zenon_syrius_wallet_flutter/utils/constants.dart';
import 'package:zenon_syrius_wallet_flutter/widgets/widgets.dart';

/// Password input field with a visibility toggle button.
class PasswordInputField extends StatefulWidget {
  /// Creates a [PasswordInputField].
  const PasswordInputField({
    required this.controller,
    required this.hintText,
    this.onSubmitted,
    this.onChanged,
    this.validator,
    this.errorText,
    this.width,
    this.expand = false,
    this.hasError = false,
    this.autofocus = false,
    this.focusNode,
    super.key,
  });

  /// Controller managing the password input text.
  final TextEditingController controller;

  /// Placeholder hint text displayed when empty.
  final String hintText;

  /// Optional callback invoked when the user submits the field.
  final void Function(String)? onSubmitted;

  /// Optional callback invoked whenever the password text changes.
  final void Function(String)? onChanged;

  /// Optional form validator returning an error message or `null`.
  final String? Function(String?)? validator;

  /// Optional error message displayed below the input field.
  final String? errorText;

  /// Optional maximum width override. Ignored when [expand] is `true`.
  final double? width;

  /// When `true`, fills all available horizontal width without capping at
  /// [kPasswordInputFieldWidth].
  final bool expand;

  /// Highlights the field border in the theme error color even when
  /// [errorText] is rendered separately.
  final bool hasError;

  /// Whether the input requests focus automatically.
  final bool autofocus;

  /// Optional focus node attached to the field.
  final FocusNode? focusNode;

  @override
  State<PasswordInputField> createState() => _PasswordInputFieldState();
}

class _PasswordInputFieldState extends State<PasswordInputField> {
  bool _obscureText = true;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final OutlineInputBorder? errorOverrideBorder = widget.hasError
        ? OutlineInputBorder(
            borderRadius: const BorderRadius.all(Radius.circular(10)),
            borderSide: BorderSide(color: tokens.error, width: 1.5),
          )
        : null;

    final Widget field = InputField(
      controller: widget.controller,
      thisNode: widget.focusNode,
      autofocus: widget.autofocus,
      obscureText: _obscureText,
      inputtedTextStyle: _obscureText
          ? tokens.monoStyle(
              fontSize: 14,
              color: tokens.textPrimary,
              letterSpacing: 1.8,
            )
          : TextStyle(fontSize: 14, color: tokens.textPrimary),
      enabledBorder: errorOverrideBorder,
      focusedBorder: errorOverrideBorder,
      suffixIcon: InkWell(
        hoverColor: Colors.transparent,
        splashColor: Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        mouseCursor: SystemMouseCursors.click,
        onTap: () {
          setState(() {
            _obscureText = !_obscureText;
          });
        },
        child: SizedBox(
          width: 36,
          height: 36,
          child: Icon(
            _obscureText
                ? Icons.visibility_off_outlined
                : Icons.visibility_outlined,
            size: 18,
            color: tokens.textSecondary,
          ),
        ),
      ),
      hintText: widget.hintText,
      onSubmitted: widget.onSubmitted,
      onChanged: widget.onChanged,
      validator: widget.validator,
      errorText: widget.errorText,
    );

    if (widget.expand) {
      return field;
    }

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: widget.width ?? kPasswordInputFieldWidth,
      ),
      child: field,
    );
  }
}
