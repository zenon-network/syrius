import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/extensions/buildcontext_extension.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/theming/syrius_theme_tokens.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/widgets/redesign/syrius_buttons.dart';

class _SyriusBlurredDialogScope extends InheritedWidget {
  const _SyriusBlurredDialogScope({required super.child});

  static bool of(BuildContext context) {
    return context.getInheritedWidgetOfExactType<_SyriusBlurredDialogScope>() !=
        null;
  }

  @override
  bool updateShouldNotify(covariant _SyriusBlurredDialogScope oldWidget) =>
      false;
}

/// Shows a modal dialog over a softly blurred backdrop with a 6 px spring rise
/// matching Screens 05, 06, 12, and 27.
Future<T?> showSyriusBlurredDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  double maxWidth = 480,
  AlignmentGeometry alignment = Alignment.center,
  EdgeInsetsGeometry padding = EdgeInsets.zero,
}) {
  final SyriusThemeTokens tokens = context.syriusTheme;
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: tokens.modalBarrierColor,
    transitionDuration: const Duration(milliseconds: 240),
    pageBuilder:
        (
          BuildContext dialogContext,
          Animation<double> animation,
          Animation<double> secondaryAnimation,
        ) {
          final bool isCompactViewport =
              MediaQuery.sizeOf(dialogContext).width < 560;
          final EdgeInsetsGeometry effectivePadding =
              padding == EdgeInsets.zero && isCompactViewport
              ? const EdgeInsets.symmetric(horizontal: 16, vertical: 16)
              : padding;
          return _SyriusBlurredDialogScope(
            child: SafeArea(
              child: Padding(
                padding: effectivePadding,
                child: Align(
                  alignment: alignment,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: maxWidth,
                      maxHeight: MediaQuery.sizeOf(dialogContext).height * 0.88,
                    ),
                    child: Material(
                      color: Colors.transparent,
                      child: builder(dialogContext),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
    transitionBuilder:
        (
          BuildContext context,
          Animation<double> animation,
          Animation<double> secondaryAnimation,
          Widget child,
        ) {
          final CurvedAnimation curved = CurvedAnimation(
            parent: animation,
            curve: const Cubic(0.2, 0.8, 0.2, 1),
          );
          return FadeTransition(
            opacity: curved,
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 6, sigmaY: 6),
              child: AnimatedBuilder(
                animation: curved,
                builder: (_, Widget? inner) => Transform.translate(
                  offset: Offset(0, 6 * (1 - curved.value)),
                  child: inner,
                ),
                child: child,
              ),
            ),
          );
        },
  );
}

/// Framed frosted-glass modal surface with header bar, hairline divider,
/// content, and optional right-aligned footer actions (`.dlg`).
class SyriusModalShell extends StatelessWidget {
  /// Creates a [SyriusModalShell].
  const SyriusModalShell({
    required this.title,
    required this.child,
    this.leadingIcon,
    this.leadingIconColor,
    this.headerTrailing,
    this.actions = const <Widget>[],
    this.showCloseButton = true,
    super.key,
  });

  /// Modal title.
  final String title;

  /// Main modal body.
  final Widget child;

  /// Optional icon rendered before [title].
  final IconData? leadingIcon;

  /// Optional tint for [leadingIcon].
  final Color? leadingIconColor;

  /// Optional widget rendered before the close icon (e.g. `How it works`).
  final Widget? headerTrailing;

  /// Footer action buttons.
  final List<Widget> actions;

  /// Whether to render the top-right close button.
  final bool showCloseButton;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final bool isDark = context.isDarkMode;
    final BorderRadius radius = BorderRadius.circular(12);

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final Widget body = constraints.hasBoundedHeight
            ? Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                  child: child,
                ),
              )
            : Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                child: child,
              );

        final bool hasAncestorBlur = _SyriusBlurredDialogScope.of(context);
        final Widget modalSurface = Container(
          decoration: BoxDecoration(
            color: tokens.glassSurface,
            borderRadius: radius,
            border: Border.all(color: tokens.border),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 12, 14),
                child: Row(
                  children: <Widget>[
                    if (leadingIcon != null) ...<Widget>[
                      Icon(
                        leadingIcon,
                        size: 18,
                        color: leadingIconColor ?? tokens.znnInk,
                      ),
                      const SizedBox(width: 8),
                    ],
                    Expanded(
                      child: Text(
                        title,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: tokens.textPrimary,
                        ),
                      ),
                    ),
                    ?headerTrailing,
                    if (showCloseButton)
                      IconButton(
                        iconSize: 17,
                        splashRadius: 16,
                        color: tokens.textMuted,
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close),
                      ),
                  ],
                ),
              ),
              Divider(height: 1, color: tokens.border),
              body,
              if (actions.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 8,
                    children: actions,
                  ),
                ),
            ],
          ),
        );

        return DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: radius,
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.16),
                blurRadius: 48,
                offset: const Offset(0, 20),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: radius,
            child: hasAncestorBlur
                ? modalSurface
                : BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
                    child: modalSurface,
                  ),
          ),
        );
      },
    );
  }
}

/// Crisp two-column metadata row (`LABEL` on left, value widget on right).
class SyriusKeyValueRow extends StatelessWidget {
  /// Creates a [SyriusKeyValueRow].
  const SyriusKeyValueRow({
    required this.label,
    required this.value,
    this.labelWidth = 90,
    super.key,
  });

  /// Micro uppercase key label.
  final String label;

  /// Value widget displayed beside [label].
  final Widget value;

  /// Fixed width for the left label column so rows align cleanly.
  final double labelWidth;

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: labelWidth,
            child: Text(label.toUpperCase(), style: tokens.microLabelStyle()),
          ),
          const SizedBox(width: 10),
          Expanded(child: value),
        ],
      ),
    );
  }
}

/// Displays a redesigned frosted confirmation dialog backed by
/// [showSyriusBlurredDialog] and [SyriusModalShell].
Future<bool?> showSyriusConfirmDialog({
  required BuildContext context,
  required String title,
  String? description,
  Widget? content,
  String? confirmLabel,
  String? cancelLabel,
  bool destructive = false,
  bool barrierDismissible = true,
  IconData? leadingIcon,
  Color? leadingIconColor,
  Key? confirmKey,
  Key? cancelKey,
  double maxWidth = 440,
}) {
  final SyriusThemeTokens tokens = context.syriusTheme;
  final String resolvedCancel = cancelLabel ?? context.l10n.cancel;
  final String resolvedConfirm = confirmLabel ?? context.l10n.confirm;

  return showSyriusBlurredDialog<bool>(
    context: context,
    maxWidth: maxWidth,
    barrierDismissible: barrierDismissible,
    builder: (BuildContext dialogContext) {
      return SyriusModalShell(
        title: title,
        leadingIcon: leadingIcon,
        leadingIconColor:
            leadingIconColor ?? (destructive ? tokens.error : tokens.znnInk),
        showCloseButton: barrierDismissible,
        actions: <Widget>[
          SyriusPillButton(
            key: cancelKey,
            label: resolvedCancel,
            onPressed: () => Navigator.of(dialogContext).pop(false),
          ),
          if (destructive)
            SyriusPillButton(
              key: confirmKey,
              label: resolvedConfirm,
              destructive: true,
              onPressed: () => Navigator.of(dialogContext).pop(true),
            )
          else
            SyriusGradientButton(
              key: confirmKey,
              label: resolvedConfirm,
              height: 38,
              onPressed: () => Navigator.of(dialogContext).pop(true),
            ),
        ],
        child:
            content ??
            Text(
              description ?? '',
              style: TextStyle(
                fontSize: 13.5,
                height: 1.45,
                color: tokens.textSecondary,
              ),
            ),
      );
    },
  );
}

/// Displays a password-gated confirmation dialog (with optional second
/// confirmation step, e.g. Pillar Disassemble per Screen 17).
///
/// Returns `true` only if [verifyPassword] succeeds and (when
/// [requireDoubleConfirm] is true) the user confirms the second prompt.
Future<bool> showSyriusPasswordConfirmDialog({
  required BuildContext context,
  required String title,
  required Future<bool> Function(String password) verifyPassword,
  String? description,
  String? confirmLabel,
  String? cancelLabel,
  String? passwordHint,
  String? wrongPasswordText,
  bool requireDoubleConfirm = false,
  String? secondStepTitle,
  String? secondStepDescription,
  String? secondStepConfirmLabel,
  bool destructive = true,
  double maxWidth = 440,
}) async {
  final bool? result = await showSyriusBlurredDialog<bool>(
    context: context,
    maxWidth: maxWidth,
    barrierDismissible: false,
    builder: (BuildContext dialogContext) => _SyriusPasswordConfirmBody(
      title: title,
      description: description,
      confirmLabel: confirmLabel,
      cancelLabel: cancelLabel,
      passwordHint: passwordHint,
      wrongPasswordText: wrongPasswordText,
      verifyPassword: verifyPassword,
      requireDoubleConfirm: requireDoubleConfirm,
      secondStepTitle: secondStepTitle,
      secondStepDescription: secondStepDescription,
      secondStepConfirmLabel: secondStepConfirmLabel,
      destructive: destructive,
    ),
  );
  return result ?? false;
}

class _SyriusPasswordConfirmBody extends StatefulWidget {
  const _SyriusPasswordConfirmBody({
    required this.title,
    required this.verifyPassword,
    required this.requireDoubleConfirm,
    required this.destructive,
    this.description,
    this.confirmLabel,
    this.cancelLabel,
    this.passwordHint,
    this.wrongPasswordText,
    this.secondStepTitle,
    this.secondStepDescription,
    this.secondStepConfirmLabel,
  });

  final String title;
  final String? description;
  final String? confirmLabel;
  final String? cancelLabel;
  final String? passwordHint;
  final String? wrongPasswordText;
  final Future<bool> Function(String password) verifyPassword;
  final bool requireDoubleConfirm;
  final String? secondStepTitle;
  final String? secondStepDescription;
  final String? secondStepConfirmLabel;
  final bool destructive;

  @override
  State<_SyriusPasswordConfirmBody> createState() =>
      _SyriusPasswordConfirmBodyState();
}

class _SyriusPasswordConfirmBodyState
    extends State<_SyriusPasswordConfirmBody> {
  final TextEditingController _passwordController = TextEditingController();
  bool _obscure = true;
  bool _verifying = false;
  bool _onSecondStep = false;
  String? _errorText;

  @override
  void dispose() {
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submitPassword() async {
    final String password = _passwordController.text;
    if (password.isEmpty || _verifying) {
      return;
    }
    setState(() {
      _verifying = true;
      _errorText = null;
    });
    bool ok = false;
    try {
      ok = await widget.verifyPassword(password);
    } on Object {
      ok = false;
    }
    if (!mounted) {
      return;
    }
    if (!ok) {
      setState(() {
        _verifying = false;
        _errorText = widget.wrongPasswordText ?? context.l10n.incorrectPassword;
      });
      _passwordController.clear();
      return;
    }
    if (widget.requireDoubleConfirm) {
      setState(() {
        _verifying = false;
        _onSecondStep = true;
      });
      return;
    }
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final SyriusThemeTokens tokens = context.syriusTheme;
    final String cancelText = widget.cancelLabel ?? context.l10n.cancel;

    if (_onSecondStep) {
      final String step2Title = widget.secondStepTitle ?? widget.title;
      final String step2Confirm =
          widget.secondStepConfirmLabel ??
          widget.confirmLabel ??
          context.l10n.confirm;
      return SyriusModalShell(
        title: step2Title,
        leadingIcon: Icons.warning_amber_rounded,
        leadingIconColor: tokens.error,
        showCloseButton: false,
        actions: <Widget>[
          SyriusPillButton(
            label: cancelText,
            onPressed: () => Navigator.of(context).pop(false),
          ),
          SyriusPillButton(
            label: step2Confirm,
            destructive: widget.destructive,
            onPressed: () => Navigator.of(context).pop(true),
          ),
        ],
        child: Text(
          widget.secondStepDescription ??
              widget.description ??
              context.l10n.actionCannotBeUndoneConfirmOnceMore,
          style: TextStyle(
            fontSize: 13.5,
            height: 1.45,
            color: tokens.textSecondary,
          ),
        ),
      );
    }

    final String primaryLabel = widget.requireDoubleConfirm
        ? context.l10n.continueText
        : (widget.confirmLabel ?? context.l10n.confirm);
    final bool canSubmit = _passwordController.text.isNotEmpty && !_verifying;

    return SyriusModalShell(
      title: widget.title,
      leadingIcon: Icons.lock_outline_rounded,
      leadingIconColor: widget.destructive ? tokens.error : tokens.znnInk,
      showCloseButton: !_verifying,
      actions: <Widget>[
        SyriusPillButton(
          label: cancelText,
          onPressed: _verifying ? null : () => Navigator.of(context).pop(false),
        ),
        if (widget.destructive && !widget.requireDoubleConfirm)
          SyriusPillButton(
            label: primaryLabel,
            destructive: true,
            isLoading: _verifying,
            onPressed: canSubmit ? () => unawaited(_submitPassword()) : null,
          )
        else
          SyriusGradientButton(
            label: primaryLabel,
            height: 38,
            isLoading: _verifying,
            onPressed: canSubmit ? () => unawaited(_submitPassword()) : null,
          ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if ((widget.description ?? '').isNotEmpty) ...<Widget>[
            Text(
              widget.description!,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.45,
                color: tokens.textSecondary,
              ),
            ),
            const SizedBox(height: 14),
          ],
          TextField(
            controller: _passwordController,
            obscureText: _obscure,
            autofocus: true,
            enabled: !_verifying,
            onChanged: (_) => setState(() => _errorText = null),
            onSubmitted: (_) {
              if (canSubmit) {
                unawaited(_submitPassword());
              }
            },
            style: TextStyle(fontSize: 14, color: tokens.textPrimary),
            decoration: InputDecoration(
              filled: true,
              fillColor: tokens.surfaceElevated,
              hintText: widget.passwordHint ?? context.l10n.password,
              errorText: _errorText,
              suffixIcon: IconButton(
                iconSize: 18,
                color: tokens.textMuted,
                onPressed: () => setState(() => _obscure = !_obscure),
                icon: Icon(
                  _obscure
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
