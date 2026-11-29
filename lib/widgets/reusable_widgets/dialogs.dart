import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/extensions/buildcontext_extension.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/theming/syrius_theme_tokens.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/widgets/redesign/syrius_buttons.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/widgets/redesign/syrius_modal.dart';

/// Displays a non-dismissible redesigned warning dialog and returns whether
/// the user confirmed the action.
Future<bool> showWarningDialog({
  required BuildContext context,
  required String title,
  required String description,
  required String buttonText,
  VoidCallback? onActionButtonPressed,
}) async {
  final SyriusThemeTokens tokens = context.syriusTheme;
  bool isPressed = false;
  await showSyriusBlurredDialog<void>(
    context: context,
    maxWidth: 440,
    barrierDismissible: false,
    builder: (BuildContext dialogContext) => SyriusModalShell(
      title: title,
      leadingIcon: Icons.warning_amber_rounded,
      leadingIconColor: tokens.warning,
      showCloseButton: false,
      actions: <Widget>[
        SyriusPillButton(
          key: const Key('dialog_cancel_button'),
          label: context.l10n.cancel,
          onPressed: () => Navigator.of(dialogContext).pop(),
        ),
        SyriusPillButton(
          key: const Key('dialog_confirm_button'),
          label: buttonText.isEmpty ? 'OK' : buttonText,
          destructive: true,
          onPressed: () {
            isPressed = true;
            if (onActionButtonPressed != null) {
              onActionButtonPressed();
            } else {
              Navigator.of(dialogContext).pop();
            }
          },
        ),
      ],
      child: Text(
        description,
        style: TextStyle(
          fontSize: 13.5,
          height: 1.45,
          color: tokens.textSecondary,
        ),
      ),
    ),
  );
  return isPressed;
}

/// Displays a redesigned confirmation dialog with "No" and "Yes" actions
/// (preserving `dialog_no_button` and `dialog_yes_button` keys).
Future<bool?> showDialogWithNoAndYesOptions({
  required BuildContext context,
  required String title,
  required bool isBarrierDismissible,
  Widget? content,
  String? description,
}) => showSyriusConfirmDialog(
  context: context,
  title: title,
  content: content,
  description: description,
  cancelLabel: 'No',
  confirmLabel: 'Yes',
  cancelKey: const Key('dialog_no_button'),
  confirmKey: const Key('dialog_yes_button'),
  destructive: true,
  barrierDismissible: isBarrierDismissible,
);

/// Displays a centered card dialog styled with the redesigned glass theme and
/// blurred backdrop.
Future<T?> showCustomDialog<T>({
  required BuildContext context,
  required Widget content,
}) => showGeneralDialog<T>(
  context: context,
  barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
  barrierDismissible: true,
  barrierColor: context.syriusTheme.modalBarrierColor,
  transitionDuration: const Duration(milliseconds: 220),
  pageBuilder:
      (
        BuildContext context,
        Animation<double> animation,
        Animation<double> secondaryAnimation,
      ) {
        final SyriusThemeTokens tokens = context.syriusTheme;
        return BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 6, sigmaY: 6),
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: context.customDialogMaxHeight,
                maxWidth: context.customDialogMaxWidth,
              ),
              child: Theme(
                data: context.newThemeData,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
                    child: Container(
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        color: tokens.glassSurface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: tokens.border),
                      ),
                      child: Material(
                        color: Colors.transparent,
                        child: SingleChildScrollView(child: content),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
);
