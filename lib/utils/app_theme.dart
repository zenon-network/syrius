import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/theming/syrius_theme_tokens.dart';
import 'package:zenon_syrius_wallet_flutter/utils/app_colors.dart';

/// Default divider styling shared across light and dark themes.
const DividerThemeData kDefaultDividerThemeData = DividerThemeData(
  thickness: 1,
  indent: 0,
  endIndent: 0,
  space: 1,
);

/// Default styling for primary [ElevatedButton] widgets.
final ButtonStyle kElevatedButtonStyle = ElevatedButton.styleFrom(
  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  shape: RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(999),
  ),
  minimumSize: const Size(55, 38),
  backgroundColor: AppColors.znnColor,
  foregroundColor: SyriusThemeTokens.dark.gradientButtonForeground,
);

/// Default styling for [OutlinedButton] widgets.
final ButtonStyle kOutlinedButtonStyle = OutlinedButton.styleFrom(
  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  shape: RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(999),
  ),
  side: const BorderSide(
    color: AppColors.znnColor,
  ),
  textStyle: kOutlinedButtonTextStyle,
);

/// Small display text style used in compact headers.
const TextStyle kDisplaySmallTextStyle = TextStyle(
  fontSize: 14,
  fontWeight: FontWeight.w400,
  fontFamilyFallback: SyriusThemeTokens.sansFontFallback,
);

/// Large body text style.
const TextStyle kBodyLargeTextStyle = TextStyle(
  fontSize: 14,
  fontWeight: FontWeight.w400,
  fontFamilyFallback: SyriusThemeTokens.sansFontFallback,
);

/// Medium body text style.
const TextStyle kBodyMediumTextStyle = TextStyle(
  fontSize: 13,
  fontWeight: FontWeight.w400,
  fontFamilyFallback: SyriusThemeTokens.sansFontFallback,
);

/// Small body text style.
const TextStyle kBodySmallTextStyle = TextStyle(
  fontSize: 11,
  fontWeight: FontWeight.w400,
  fontFamilyFallback: SyriusThemeTokens.sansFontFallback,
);

/// Large headline text style.
const TextStyle kHeadlineLargeTextStyle = TextStyle(
  fontSize: 26,
  fontWeight: FontWeight.w600,
  fontFamilyFallback: SyriusThemeTokens.sansFontFallback,
);

/// Medium headline text style.
const TextStyle kHeadlineMediumTextStyle = TextStyle(
  fontSize: 22,
  fontWeight: FontWeight.w600,
  fontFamilyFallback: SyriusThemeTokens.sansFontFallback,
);

/// Small headline text style.
const TextStyle kHeadlineSmallTextStyle = TextStyle(
  fontSize: 16,
  fontWeight: FontWeight.w500,
  fontFamilyFallback: SyriusThemeTokens.sansFontFallback,
);

/// Text style used inside [OutlinedButton] labels.
const TextStyle kOutlinedButtonTextStyle = TextStyle(
  fontSize: 14,
  fontWeight: FontWeight.w500,
  fontFamilyFallback: SyriusThemeTokens.sansFontFallback,
);

/// Text style used inside [TextButton] labels.
const TextStyle kTextButtonTextStyle = TextStyle(
  fontSize: 13,
  fontWeight: FontWeight.w500,
  fontFamilyFallback: SyriusThemeTokens.sansFontFallback,
);

/// Medium title text style using the secondary subtitle color.
const TextStyle kTitleMediumTextStyle = TextStyle(
  fontSize: 13,
  fontWeight: FontWeight.w500,
  color: AppColors.subtitleColor,
  fontFamilyFallback: SyriusThemeTokens.sansFontFallback,
);

/// Small title text style using the secondary subtitle color.
const TextStyle kTitleSmallTextStyle = TextStyle(
  fontSize: 11,
  fontWeight: FontWeight.w400,
  color: AppColors.subtitleColor,
  fontFamilyFallback: SyriusThemeTokens.sansFontFallback,
);

/// Default theme configuration for [TextButton] widgets.
final TextButtonThemeData kTextButtonThemeData = TextButtonThemeData(
  style: TextButton.styleFrom(
    textStyle: kTextButtonTextStyle,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    minimumSize: const Size(48, 30),
    backgroundColor: Colors.transparent,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(999),
    ),
  ),
);

/// Base text style for form input hints.
const TextStyle kHintTextStyle = TextStyle(
  fontWeight: FontWeight.w400,
  fontSize: 14,
  fontFamilyFallback: SyriusThemeTokens.sansFontFallback,
);

/// Text style for validation errors on text form fields.
const TextStyle kTextFormFieldErrorStyle = TextStyle(
  color: AppColors.errorColor,
  fontSize: 12,
);

/// Default rounded outline border for text input fields (`--r: 8px`).
const OutlineInputBorder kOutlineInputBorder = OutlineInputBorder(
  borderRadius: BorderRadius.all(Radius.circular(8)),
);

/// Light and dark [ThemeData] definitions for Syrius.
class AppTheme {
  AppTheme._();

  static ThemeData _buildAppTheme({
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
      dialogTheme: DialogThemeData(
        backgroundColor: tokens.surface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: tokens.border),
        ),
      ),
      cardTheme: CardThemeData(
        color: tokens.surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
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
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: tokens.surfaceLevel3,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: tokens.border),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.14),
              blurRadius: 16,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        textStyle: TextStyle(fontSize: 12.5, color: tokens.textPrimary),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      ),
      textButtonTheme: TextButtonThemeData(
        style: kTextButtonThemeData.style?.copyWith(
          foregroundColor: WidgetStatePropertyAll<Color>(tokens.textPrimary),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: kOutlinedButtonStyle.copyWith(
          side: WidgetStatePropertyAll<BorderSide>(
            BorderSide(color: tokens.border),
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (Set<WidgetState> states) {
              if (states.contains(WidgetState.disabled)) {
                return tokens.textMuted;
              }
              return tokens.textPrimary;
            },
          ),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: kElevatedButtonStyle,
      ),
      scaffoldBackgroundColor: tokens.shellBackground,
      textSelectionTheme: TextSelectionThemeData(
        selectionColor: isDark
            ? Colors.white.withValues(alpha: 0.14)
            : tokens.znnBrand.withValues(alpha: 0.2),
        cursorColor: tokens.znnInk,
        selectionHandleColor: tokens.znnInk,
      ),
      inputDecorationTheme: InputDecorationTheme(
        fillColor: tokens.surfaceElevated,
        hintStyle: kHintTextStyle.copyWith(color: tokens.textMuted),
        errorStyle: TextStyle(color: tokens.error, fontSize: 12),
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
      ),
      dividerTheme: kDefaultDividerThemeData.copyWith(color: tokens.border),
      iconTheme: IconThemeData(color: tokens.textSecondary),
      textTheme: TextTheme(
        bodyLarge: kBodyLargeTextStyle.copyWith(color: tokens.textPrimary),
        bodyMedium: kBodyMediumTextStyle.copyWith(color: tokens.textPrimary),
        bodySmall: kBodySmallTextStyle.copyWith(color: tokens.textSecondary),
        titleMedium: kTitleMediumTextStyle.copyWith(
          color: tokens.textSecondary,
        ),
        titleSmall: kTitleSmallTextStyle.copyWith(color: tokens.textMuted),
        headlineLarge: kHeadlineLargeTextStyle.copyWith(
          color: tokens.textPrimary,
        ),
        headlineMedium: kHeadlineMediumTextStyle.copyWith(
          color: tokens.textPrimary,
        ),
        headlineSmall: kHeadlineSmallTextStyle.copyWith(
          color: tokens.textPrimary,
        ),
      ),
      unselectedWidgetColor: tokens.textMuted,
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith<Color?>(
          (Set<WidgetState> states) {
            if (states.contains(WidgetState.selected)) {
              return tokens.gradientButtonForeground;
            }
            return tokens.textPrimary;
          },
        ),
        trackColor: WidgetStateProperty.resolveWith<Color?>(
          (Set<WidgetState> states) {
            if (states.contains(WidgetState.selected)) {
              return tokens.znnBrand;
            }
            return tokens.border;
          },
        ),
        trackOutlineColor: const WidgetStatePropertyAll<Color>(
          Colors.transparent,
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
      checkboxTheme: CheckboxThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
        side: BorderSide(color: tokens.textMuted, width: 1.5),
        fillColor: WidgetStateProperty.resolveWith<Color?>(
          (Set<WidgetState> states) {
            if (states.contains(WidgetState.disabled)) {
              return null;
            }
            if (states.contains(WidgetState.selected)) {
              return tokens.znnBrand;
            }
            return Colors.transparent;
          },
        ),
        checkColor: WidgetStatePropertyAll<Color>(
          tokens.gradientButtonForeground,
        ),
      ),
      colorScheme: colorScheme,
    );
  }

  /// Light mode application theme.
  static final ThemeData lightTheme = _buildAppTheme(
    brightness: Brightness.light,
    tokens: SyriusThemeTokens.light,
  );

  /// Dark mode application theme.
  static final ThemeData darkTheme = _buildAppTheme(
    brightness: Brightness.dark,
    tokens: SyriusThemeTokens.dark,
  );
}
