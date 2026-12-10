import 'package:flutter/material.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/theming/syrius_theme_tokens.dart';
import 'package:zenon_syrius_wallet_flutter/utils/app_colors.dart';

const DividerThemeData _kDefaultDividerThemeData = DividerThemeData(
  thickness: 1,
  indent: 0,
  endIndent: 0,
  space: 1,
);

const OutlineInputBorder _kOutlineInputBorder = OutlineInputBorder(
  borderRadius: BorderRadius.all(Radius.circular(8)),
);

const TextStyle _kHintTextStyle = TextStyle(
  fontWeight: FontWeight.w400,
  fontSize: 14,
  fontFamilyFallback: SyriusThemeTokens.sansFontFallback,
);

TextStyle _sansStyle(double fontSize, FontWeight fontWeight, {Color? color}) =>
    TextStyle(
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color,
      fontFamilyFallback: SyriusThemeTokens.sansFontFallback,
    );

final ButtonStyle _kAppElevatedButtonStyle = ElevatedButton.styleFrom(
  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
  minimumSize: const Size(55, 38),
  backgroundColor: AppColors.znnColor,
  foregroundColor: SyriusThemeTokens.dark.gradientButtonForeground,
);

final ButtonStyle _kAppOutlinedButtonStyle = OutlinedButton.styleFrom(
  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
  side: const BorderSide(color: AppColors.znnColor),
  textStyle: _sansStyle(14, FontWeight.w500),
);

final ButtonStyle _kAppTextButtonStyle = TextButton.styleFrom(
  textStyle: _sansStyle(13, FontWeight.w500),
  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  minimumSize: const Size(48, 30),
  backgroundColor: Colors.transparent,
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
);

final ElevatedButtonThemeData _kNewElevatedButtonThemeData =
    ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: AppColors.znnColor,
        disabledMouseCursor: SystemMouseCursors.forbidden,
        enabledMouseCursor: SystemMouseCursors.click,
        foregroundColor: SyriusThemeTokens.dark.gradientButtonForeground,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
      ),
    );

final FilledButtonThemeData _kNewFilledButtonThemeData = FilledButtonThemeData(
  style: FilledButton.styleFrom(
    disabledMouseCursor: SystemMouseCursors.forbidden,
    enabledMouseCursor: SystemMouseCursors.click,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
  ),
);

final IconButtonThemeData _kNewIconButtonThemeData = IconButtonThemeData(
  style: IconButton.styleFrom(
    disabledMouseCursor: SystemMouseCursors.forbidden,
    enabledMouseCursor: SystemMouseCursors.click,
  ),
);

final OutlinedButtonThemeData _kNewOutlinedButtonThemeData =
    OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        disabledMouseCursor: SystemMouseCursors.forbidden,
        enabledMouseCursor: SystemMouseCursors.click,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
        side: const BorderSide(color: AppColors.znnColor),
      ),
    );

ThemeData _buildThemeData({
  required Brightness brightness,
  required SyriusThemeTokens tokens,
  required ElevatedButtonThemeData elevatedButtonTheme,
  required OutlinedButtonThemeData outlinedButtonTheme,
  required TextButtonThemeData textButtonTheme,
  required TextSelectionThemeData textSelectionTheme,
  required InputDecorationTheme inputDecorationTheme,
  required bool nullDisabledCheckboxFill,
  TooltipThemeData? tooltipTheme,
  FilledButtonThemeData? filledButtonTheme,
  IconButtonThemeData? iconButtonTheme,
  TextTheme? textTheme,
  Color? unselectedWidgetColor,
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
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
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
    tooltipTheme: tooltipTheme,
    textButtonTheme: textButtonTheme,
    outlinedButtonTheme: outlinedButtonTheme,
    elevatedButtonTheme: elevatedButtonTheme,
    filledButtonTheme: filledButtonTheme,
    iconButtonTheme: iconButtonTheme,
    scaffoldBackgroundColor: tokens.shellBackground,
    textSelectionTheme: textSelectionTheme,
    inputDecorationTheme: inputDecorationTheme,
    dividerTheme: _kDefaultDividerThemeData.copyWith(color: tokens.border),
    iconTheme: IconThemeData(color: tokens.textSecondary),
    textTheme: textTheme,
    unselectedWidgetColor: unselectedWidgetColor,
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
    radioTheme: RadioThemeData(
      fillColor: WidgetStateProperty.resolveWith<Color?>((
        Set<WidgetState> states,
      ) {
        if (states.contains(WidgetState.disabled)) {
          return null;
        }
        if (states.contains(WidgetState.selected)) {
          return tokens.znnBrand;
        }
        return tokens.textMuted;
      }),
    ),
    checkboxTheme: CheckboxThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
      side: BorderSide(color: tokens.textMuted, width: 1.5),
      fillColor: WidgetStateProperty.resolveWith<Color?>((
        Set<WidgetState> states,
      ) {
        if (nullDisabledCheckboxFill && states.contains(WidgetState.disabled)) {
          return null;
        }
        if (states.contains(WidgetState.selected)) {
          return tokens.znnBrand;
        }
        return Colors.transparent;
      }),
      checkColor: WidgetStatePropertyAll<Color>(
        tokens.gradientButtonForeground,
      ),
    ),
    colorScheme: colorScheme,
  );
}

InputDecorationTheme _buildInputDecorationTheme(
  SyriusThemeTokens tokens, {
  bool filled = false,
  FloatingLabelBehavior floatingLabelBehavior = FloatingLabelBehavior.auto,
  bool includeIconColors = false,
}) => InputDecorationTheme(
  fillColor: tokens.surfaceElevated,
  filled: filled,
  floatingLabelBehavior: floatingLabelBehavior,
  hintStyle: _kHintTextStyle.copyWith(color: tokens.textMuted),
  errorStyle: TextStyle(color: tokens.error, fontSize: 12),
  enabledBorder: _kOutlineInputBorder.copyWith(
    borderSide: BorderSide(color: tokens.border),
  ),
  disabledBorder: _kOutlineInputBorder.copyWith(
    borderSide: BorderSide(color: tokens.border),
  ),
  focusedBorder: _kOutlineInputBorder.copyWith(
    borderSide: BorderSide(color: tokens.borderStrong),
  ),
  errorBorder: _kOutlineInputBorder.copyWith(
    borderSide: BorderSide(color: tokens.error, width: 1.5),
  ),
  focusedErrorBorder: _kOutlineInputBorder.copyWith(
    borderSide: BorderSide(color: tokens.error, width: 1.5),
  ),
  iconColor: includeIconColors ? tokens.znnInk : null,
  prefixIconColor: includeIconColors ? tokens.textMuted : null,
  suffixIconColor: includeIconColors ? tokens.textSecondary : null,
);

/// Light and dark [ThemeData] definitions for Syrius.
class AppTheme {
  AppTheme._();

  static ThemeData _buildAppTheme({
    required Brightness brightness,
    required SyriusThemeTokens tokens,
  }) {
    final bool isDark = brightness == Brightness.dark;
    return _buildThemeData(
      brightness: brightness,
      tokens: tokens,
      nullDisabledCheckboxFill: true,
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
        style: _kAppTextButtonStyle.copyWith(
          foregroundColor: WidgetStatePropertyAll<Color>(tokens.textPrimary),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: _kAppOutlinedButtonStyle.copyWith(
          side: WidgetStatePropertyAll<BorderSide>(
            BorderSide(color: tokens.border),
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (Set<WidgetState> states) => states.contains(WidgetState.disabled)
                ? tokens.textMuted
                : tokens.textPrimary,
          ),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: _kAppElevatedButtonStyle,
      ),
      textSelectionTheme: TextSelectionThemeData(
        selectionColor: isDark
            ? Colors.white.withValues(alpha: 0.14)
            : tokens.znnBrand.withValues(alpha: 0.2),
        cursorColor: tokens.znnInk,
        selectionHandleColor: tokens.znnInk,
      ),
      inputDecorationTheme: _buildInputDecorationTheme(tokens),
      textTheme: TextTheme(
        bodyLarge: _sansStyle(14, FontWeight.w400, color: tokens.textPrimary),
        bodyMedium: _sansStyle(13, FontWeight.w400, color: tokens.textPrimary),
        bodySmall: _sansStyle(11, FontWeight.w400, color: tokens.textSecondary),
        titleMedium: _sansStyle(
          13,
          FontWeight.w500,
          color: tokens.textSecondary,
        ),
        titleSmall: _sansStyle(11, FontWeight.w400, color: tokens.textMuted),
        headlineLarge: _sansStyle(
          26,
          FontWeight.w600,
          color: tokens.textPrimary,
        ),
        headlineMedium: _sansStyle(
          22,
          FontWeight.w600,
          color: tokens.textPrimary,
        ),
        headlineSmall: _sansStyle(
          16,
          FontWeight.w500,
          color: tokens.textPrimary,
        ),
      ),
      unselectedWidgetColor: tokens.textMuted,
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

ThemeData _buildNewTheme({
  required Brightness brightness,
  required SyriusThemeTokens tokens,
}) => _buildThemeData(
  brightness: brightness,
  tokens: tokens,
  nullDisabledCheckboxFill: false,
  elevatedButtonTheme: _kNewElevatedButtonThemeData,
  filledButtonTheme: _kNewFilledButtonThemeData,
  iconButtonTheme: _kNewIconButtonThemeData,
  outlinedButtonTheme: _kNewOutlinedButtonThemeData,
  textSelectionTheme: TextSelectionThemeData(
    cursorColor: tokens.znnInk,
    selectionHandleColor: tokens.znnInk,
    selectionColor: tokens.znnBrand.withValues(alpha: 0.22),
  ),
  inputDecorationTheme: _buildInputDecorationTheme(
    tokens,
    filled: true,
    floatingLabelBehavior: FloatingLabelBehavior.always,
    includeIconColors: true,
  ),
  textButtonTheme: TextButtonThemeData(
    style: TextButton.styleFrom(
      backgroundColor: Colors.transparent,
      foregroundColor: tokens.textPrimary,
      disabledMouseCursor: SystemMouseCursors.forbidden,
      enabledMouseCursor: SystemMouseCursors.click,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
    ),
  ),
);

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
