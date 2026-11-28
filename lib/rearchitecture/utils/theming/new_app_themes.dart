import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/theming/syrius_theme_tokens.dart';
import 'package:zenon_syrius_wallet_flutter/utils/utils.dart';

final ElevatedButtonThemeData _kElevatedButtonThemeData =
    ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: AppColors.znnColor,
        disabledMouseCursor: SystemMouseCursors.forbidden,
        enabledMouseCursor: SystemMouseCursors.click,
        foregroundColor: SyriusThemeTokens.dark.gradientButtonForeground,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(999),
        ),
      ),
    );

final FilledButtonThemeData _kFilledButtonThemeData = FilledButtonThemeData(
  style: FilledButton.styleFrom(
    disabledMouseCursor: SystemMouseCursors.forbidden,
    enabledMouseCursor: SystemMouseCursors.click,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(999),
    ),
  ),
);

final IconButtonThemeData _kIconButtonThemeData = IconButtonThemeData(
  style: IconButton.styleFrom(
    disabledMouseCursor: SystemMouseCursors.forbidden,
    enabledMouseCursor: SystemMouseCursors.click,
  ),
);

final OutlinedButtonThemeData _kOutlinedButtonThemeData =
    OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        disabledMouseCursor: SystemMouseCursors.forbidden,
        enabledMouseCursor: SystemMouseCursors.click,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(999),
        ),
        side: const BorderSide(
          color: AppColors.znnColor,
        ),
      ),
    );

ThemeData _buildNewTheme({
  required Brightness brightness,
  required SyriusThemeTokens tokens,
}) {
  final bool isDark = brightness == Brightness.dark;
  final ColorScheme colorScheme = isDark
      ? ColorScheme.dark(
          primary: tokens.znnInk,
          onPrimary: tokens.gradientButtonForeground,
          primaryContainer: tokens.surfaceElevated,
          onPrimaryContainer: tokens.textPrimary,
          secondary: tokens.qsrInk,
          onSecondary: Colors.white,
          secondaryContainer: tokens.surfaceLevel3,
          onSecondaryContainer: tokens.textPrimary,
          surface: tokens.surface,
          onSurface: tokens.textPrimary,
          onSurfaceVariant: tokens.textSecondary,
          surfaceContainerHighest: tokens.surfaceLevel3,
          outline: tokens.border,
          outlineVariant: tokens.borderStrong,
          error: tokens.error,
          onError: Colors.white,
        )
      : ColorScheme.light(
          primary: tokens.znnInk,
          primaryContainer: tokens.surfaceElevated,
          onPrimaryContainer: tokens.textPrimary,
          secondary: tokens.qsrInk,
          onSecondary: Colors.white,
          secondaryContainer: tokens.surfaceLevel3,
          onSecondaryContainer: tokens.textPrimary,
          surface: tokens.surface,
          onSurface: tokens.textPrimary,
          onSurfaceVariant: tokens.textSecondary,
          surfaceContainerHighest: tokens.surfaceLevel3,
          outline: tokens.border,
          outlineVariant: tokens.borderStrong,
          error: tokens.error,
        );

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    extensions: <ThemeExtension<dynamic>>[tokens],
    hoverColor: tokens.surfaceLevel3,
    cardTheme: CardThemeData(
      color: tokens.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: tokens.surface,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: tokens.border),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: tokens.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 8,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: tokens.border),
      ),
      textStyle: TextStyle(fontSize: 13.5, color: tokens.textPrimary),
    ),
    colorScheme: colorScheme,
    dividerTheme: kDefaultDividerThemeData.copyWith(color: tokens.border),
    elevatedButtonTheme: _kElevatedButtonThemeData,
    filledButtonTheme: _kFilledButtonThemeData,
    iconButtonTheme: _kIconButtonThemeData,
    iconTheme: IconThemeData(color: tokens.textSecondary),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: tokens.znnInk,
      selectionHandleColor: tokens.znnInk,
      selectionColor: tokens.znnBrand.withValues(alpha: 0.22),
    ),
    inputDecorationTheme: InputDecorationTheme(
      fillColor: tokens.surfaceElevated,
      filled: true,
      floatingLabelBehavior: FloatingLabelBehavior.always,
      errorStyle: TextStyle(color: tokens.error, fontSize: 12),
      hintStyle: kHintTextStyle.copyWith(color: tokens.textMuted),
      enabledBorder: kOutlineInputBorder.copyWith(
        borderSide: BorderSide(color: tokens.border),
      ),
      disabledBorder: kOutlineInputBorder.copyWith(
        borderSide: BorderSide(color: tokens.border),
      ),
      focusedBorder: kOutlineInputBorder.copyWith(
        borderSide: BorderSide(color: tokens.borderStrong),
      ),
      errorBorder: kOutlineInputBorder.copyWith(
        borderSide: BorderSide(color: tokens.error, width: 1.5),
      ),
      focusedErrorBorder: kOutlineInputBorder.copyWith(
        borderSide: BorderSide(color: tokens.error, width: 1.5),
      ),
      iconColor: tokens.znnInk,
      prefixIconColor: tokens.textMuted,
      suffixIconColor: tokens.textSecondary,
    ),
    outlinedButtonTheme: _kOutlinedButtonThemeData,
    scaffoldBackgroundColor: tokens.shellBackground,
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        backgroundColor: Colors.transparent,
        foregroundColor: tokens.textPrimary,
        disabledMouseCursor: SystemMouseCursors.forbidden,
        enabledMouseCursor: SystemMouseCursors.click,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith<Color?>(
        (Set<WidgetState> states) => states.contains(WidgetState.selected)
            ? tokens.gradientButtonForeground
            : tokens.textPrimary,
      ),
      trackColor: WidgetStateProperty.resolveWith<Color?>(
        (Set<WidgetState> states) => states.contains(WidgetState.selected)
            ? tokens.znnBrand
            : tokens.border,
      ),
      trackOutlineColor: const WidgetStatePropertyAll<Color>(
        Colors.transparent,
      ),
    ),
    checkboxTheme: CheckboxThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
      side: BorderSide(color: tokens.textMuted, width: 1.5),
      fillColor: WidgetStateProperty.resolveWith<Color?>(
        (Set<WidgetState> states) => states.contains(WidgetState.selected)
            ? tokens.znnBrand
            : Colors.transparent,
      ),
      checkColor: WidgetStatePropertyAll<Color>(
        tokens.gradientButtonForeground,
      ),
    ),
    radioTheme: RadioThemeData(
      fillColor: WidgetStateProperty.resolveWith<Color?>(
        (Set<WidgetState> states) {
          if (states.contains(WidgetState.disabled)) {
            return null;
          }
          if (states.contains(WidgetState.selected)) {
            return tokens.znnBrand;
          }
          return tokens.textMuted;
        },
      ),
    ),
  );
}

/// The new light theme aligned with the Syrius redesign tokens.
final ThemeData newLightTheme = _buildNewTheme(
  brightness: Brightness.light,
  tokens: SyriusThemeTokens.light,
);

/// The new dark theme aligned with the Syrius redesign tokens.
final ThemeData newDarkTheme = _buildNewTheme(
  brightness: Brightness.dark,
  tokens: SyriusThemeTokens.dark,
);
