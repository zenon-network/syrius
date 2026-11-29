import 'package:flutter/material.dart';

/// Semantic design tokens for the redesigned Syrius light and dark themes,
/// aligned with `syrius-redesign.html` CSS custom properties.
@immutable
class SyriusThemeTokens extends ThemeExtension<SyriusThemeTokens> {
  /// Creates a [SyriusThemeTokens] palette.
  const SyriusThemeTokens({
    required this.shellBackground,
    required this.surface,
    required this.surfaceElevated,
    required this.surfaceLevel3,
    required this.surfaceSubtle,
    required this.glassSurface,
    required this.border,
    required this.borderStrong,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.znnGreen,
    required this.znnInk,
    required this.qsrBlue,
    required this.qsrInk,
    required this.ztsMagenta,
    required this.pinkInk,
    required this.warning,
    required this.warningSurface,
    required this.warningBorder,
    required this.error,
    required this.errorSurface,
    required this.errorBorder,
    required this.successSurface,
    required this.successForeground,
    required this.infoSurface,
    required this.infoForeground,
    required this.releaseSurface,
    required this.releaseForeground,
    required this.railActiveSurface,
    required this.heroGlowLeft,
    required this.heroGlowRight,
    required this.ambientGreen,
    required this.ambientViolet,
    required this.ambientBlue,
    required this.gradientButtonForeground,
    required this.onZnn,
    required this.modalBarrierColor,
  });

  /// Exact dark-mode tokens matching `syrius-redesign.html` `:root`.
  static const SyriusThemeTokens dark = SyriusThemeTokens(
    shellBackground: Color(0xFF1B1C1B),
    surface: Color(0xFF262726),
    surfaceElevated: Color(0xFF2E302E),
    surfaceLevel3: Color(0xFF363836),
    surfaceSubtle: Color(0xFF202120),
    glassSurface: Color(0xDB262726),
    border: Color(0xFF383A38),
    borderStrong: Color(0xFF565A56),
    textPrimary: Color(0xFFF1F4F1),
    textSecondary: Color(0xFFA5AAA5),
    textMuted: Color(0xFF717671),
    znnGreen: Color(0xFF4FD166),
    znnInk: Color(0xFF4FD166),
    qsrBlue: Color(0xFF006AFF),
    qsrInk: Color(0xFF5B9DFF),
    ztsMagenta: Color(0xFFF91690),
    pinkInk: Color(0xFFFF5FB3),
    warning: Color(0xFFDAB544),
    warningSurface: Color(0xFF383324),
    warningBorder: Color(0xFF5C5231),
    error: Color(0xFFF40442),
    errorSurface: Color(0xFF3C2028),
    errorBorder: Color(0xFF6B2B3C),
    successSurface: Color(0xFF253A29),
    successForeground: Color(0xFF4FD166),
    infoSurface: Color(0xFF203044),
    infoForeground: Color(0xFF5B9DFF),
    releaseSurface: Color(0xFF3E2233),
    releaseForeground: Color(0xFFFF5FB3),
    railActiveSurface: Color(0xFF262726),
    heroGlowLeft: Color(0xFF2D4531),
    heroGlowRight: Color(0xFF223249),
    ambientGreen: Color(0x2E4FD166),
    ambientViolet: Color(0x24F91690),
    ambientBlue: Color(0x2E006AFF),
    gradientButtonForeground: Color(0xFF04140A),
    onZnn: Color(0xFF06230D),
    modalBarrierColor: Color(0x59000000),
  );

  /// Exact light-mode tokens matching `syrius-redesign.html`
  /// `[data-theme="light"]`.
  static const SyriusThemeTokens light = SyriusThemeTokens(
    shellBackground: Color(0xFFEAEAEA),
    surface: Color(0xFFF6F7F6),
    surfaceElevated: Color(0xFFFFFFFF),
    surfaceLevel3: Color(0xFFEEF0EE),
    surfaceSubtle: Color(0xFFEEF0EE),
    glassSurface: Color(0xE0F6F7F6),
    border: Color(0xFFD5D8D5),
    borderStrong: Color(0xFFB0B5B0),
    textPrimary: Color(0xFF141614),
    textSecondary: Color(0xFF535853),
    textMuted: Color(0xFF858A85),
    znnGreen: Color(0xFF168A35),
    znnInk: Color(0xFF168A35),
    qsrBlue: Color(0xFF006AFF),
    qsrInk: Color(0xFF0058D6),
    ztsMagenta: Color(0xFFF91690),
    pinkInk: Color(0xFFD92F8C),
    warning: Color(0xFF93700A),
    warningSurface: Color(0xFFF8F0DA),
    warningBorder: Color(0xFFE0C884),
    error: Color(0xFFD40037),
    errorSurface: Color(0xFFFCE6EC),
    errorBorder: Color(0xFFECAAB8),
    successSurface: Color(0xFFDCF2E2),
    successForeground: Color(0xFF168A35),
    infoSurface: Color(0xFFDCE8FC),
    infoForeground: Color(0xFF0058D6),
    releaseSurface: Color(0xFFFBDCEB),
    releaseForeground: Color(0xFFD92F8C),
    railActiveSurface: Color(0xFFF6F7F6),
    heroGlowLeft: Color(0xFFD8F0DC),
    heroGlowRight: Color(0xFFCFDFF6),
    ambientGreen: Color(0x244FD166),
    ambientViolet: Color(0x1CF91690),
    ambientBlue: Color(0x22006AFF),
    gradientButtonForeground: Color(0xFF04140A),
    onZnn: Color(0xFF06230D),
    modalBarrierColor: Color(0x59000000),
  );

  /// Outer window, sidebar rail, and canvas backdrop color (`--bg`).
  final Color shellBackground;

  /// Primary card, table container, and bottom strip background (`--card`).
  final Color surface;

  /// Elevated input, pill button, and expanded row surface (`--card2`).
  final Color surfaceElevated;

  /// Level-3 surface used for active segmented thumbs, tooltips, hover icons,
  /// and highlighted command rows (`--card3`).
  final Color surfaceLevel3;

  /// Recessed sub-surface used inside nested boxes and search inputs.
  final Color surfaceSubtle;

  /// Translucent frosted glass background for dialogs, drawers, and toasts
  /// (`--glass`).
  final Color glassSurface;

  /// Default 1px hairline border and divider color (`--line`).
  final Color border;

  /// Emphasized border color for focused fields and active outlines.
  final Color borderStrong;

  /// Primary foreground text color (`--fg`).
  final Color textPrimary;

  /// Secondary foreground text color for metadata and labels (`--dim`).
  final Color textSecondary;

  /// Muted micro-label, caption, and hint foreground color (`--faint`).
  final Color textMuted;

  /// Theme-safe ZNN green accent for text and icons (matches `--znn-ink`).
  final Color znnGreen;

  /// High-contrast ZNN ink color for text and icons (`--znn-ink`).
  final Color znnInk;

  /// Solid QSR brand blue color for coins, meters, and badges (`--qsr`).
  final Color qsrBlue;

  /// High-contrast QSR ink color for text and icons (`--qsr-ink`).
  final Color qsrInk;

  /// Solid ZTS/plasma pink accent color (`--pink`).
  final Color ztsMagenta;

  /// High-contrast pink ink color for text and icons (`--pink-ink`).
  final Color pinkInk;

  /// Warning accent color (`--warn`).
  final Color warning;

  /// Warning banner background fill.
  final Color warningSurface;

  /// Warning banner hairline border.
  final Color warningBorder;

  /// Destructive/error accent color (`--err`).
  final Color error;

  /// Error badge/banner background fill.
  final Color errorSurface;

  /// Error badge/banner hairline border.
  final Color errorBorder;

  /// Positive status badge background.
  final Color successSurface;

  /// Positive status badge foreground.
  final Color successForeground;

  /// Informational / countdown badge background.
  final Color infoSurface;

  /// Informational / countdown badge foreground.
  final Color infoForeground;

  /// Release tag pill background.
  final Color releaseSurface;

  /// Release tag pill foreground.
  final Color releaseForeground;

  /// Active sidebar navigation item background (`--card`).
  final Color railActiveSurface;

  /// Top-left green glow color on the Home hero card.
  final Color heroGlowLeft;

  /// Bottom-right blue glow color on the Home hero card.
  final Color heroGlowRight;

  /// Ambient backdrop top-left green glow.
  final Color ambientGreen;

  /// Ambient backdrop pink/violet glow.
  final Color ambientViolet;

  /// Ambient backdrop bottom-right blue glow.
  final Color ambientBlue;

  /// High-contrast text/icon color placed over the plasma gradient CTA.
  final Color gradientButtonForeground;

  /// High-contrast text/icon color placed over solid ZNN green (`--on-znn`).
  final Color onZnn;

  /// Backdrop dimming overlay color behind modals.
  final Color modalBarrierColor;

  /// Alias for [surfaceLevel3] (`--card3`).
  Color get card3 => surfaceLevel3;

  /// Alias for [pinkInk] (`--pink-ink`).
  Color get ztsInk => pinkInk;

  /// Solid ZNN brand green (`--znn`, `#4FD166`) for coins, switches, and fills.
  Color get znnBrand => const Color(0xFF4FD166);

  /// Solid QSR brand blue (`--qsr`, `#006AFF`) for coins and meters.
  Color get qsrBrand => const Color(0xFF006AFF);

  /// Solid ZTS/Zap brand pink (`--pink`, `#F91690`) for coins, sparks, and dots.
  Color get pinkBrand => const Color(0xFFF91690);

  /// Signature Zenon 100-degree 3-stop plasma pill gradient
  /// (`linear-gradient(100deg, #4fd166, #35b7a0 55%, #006aff)`).
  LinearGradient get primaryGradient => const LinearGradient(
    begin: Alignment(-1, -0.18),
    end: Alignment(1, 0.18),
    colors: <Color>[Color(0xFF4FD166), Color(0xFF35B7A0), Color(0xFF006AFF)],
    stops: <double>[0, 0.55, 1],
  );

  /// Signature Home balance hero banner fallback gradient.
  LinearGradient get heroBannerGradient => LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: <Color>[heroGlowLeft, surface, heroGlowRight],
    stops: const <double>[0, 0.48, 1],
  );

  /// Monospace font family stack for addresses, hashes, labels, and tabular
  /// figures.
  static const List<String> monoFontFallback = <String>[
    'JetBrains Mono',
    'SF Mono',
    'Menlo',
    'Consolas',
    'Roboto Mono',
    'monospace',
  ];

  /// Sans-serif font fallback stack preferring Space Grotesk when installed
  /// locally and falling back gracefully to native desktop UI fonts.
  static const List<String> sansFontFallback = <String>[
    'Space Grotesk',
    'SF Pro Text',
    'Segoe UI',
    'Inter',
    'Roboto',
    'sans-serif',
  ];

  /// Standard monospace text style with tabular numerals.
  TextStyle monoStyle({
    double fontSize = 13,
    FontWeight fontWeight = FontWeight.w400,
    Color? color,
    double? letterSpacing,
    double? height,
  }) {
    return TextStyle(
      fontFamily: 'JetBrains Mono',
      fontFamilyFallback: monoFontFallback,
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color ?? textPrimary,
      letterSpacing: letterSpacing,
      height: height,
      fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
    );
  }

  /// Small-caps uppercase monospace micro-label style matching CSS `.lab`.
  TextStyle microLabelStyle({Color? color}) {
    return monoStyle(
      fontSize: 11,
      fontWeight: FontWeight.w500,
      letterSpacing: 0.66,
      color: color ?? textMuted,
    );
  }

  @override
  SyriusThemeTokens copyWith({
    Color? shellBackground,
    Color? surface,
    Color? surfaceElevated,
    Color? surfaceLevel3,
    Color? surfaceSubtle,
    Color? glassSurface,
    Color? border,
    Color? borderStrong,
    Color? textPrimary,
    Color? textSecondary,
    Color? textMuted,
    Color? znnGreen,
    Color? znnInk,
    Color? qsrBlue,
    Color? qsrInk,
    Color? ztsMagenta,
    Color? pinkInk,
    Color? warning,
    Color? warningSurface,
    Color? warningBorder,
    Color? error,
    Color? errorSurface,
    Color? errorBorder,
    Color? successSurface,
    Color? successForeground,
    Color? infoSurface,
    Color? infoForeground,
    Color? releaseSurface,
    Color? releaseForeground,
    Color? railActiveSurface,
    Color? heroGlowLeft,
    Color? heroGlowRight,
    Color? ambientGreen,
    Color? ambientViolet,
    Color? ambientBlue,
    Color? gradientButtonForeground,
    Color? onZnn,
    Color? modalBarrierColor,
  }) {
    return SyriusThemeTokens(
      shellBackground: shellBackground ?? this.shellBackground,
      surface: surface ?? this.surface,
      surfaceElevated: surfaceElevated ?? this.surfaceElevated,
      surfaceLevel3: surfaceLevel3 ?? this.surfaceLevel3,
      surfaceSubtle: surfaceSubtle ?? this.surfaceSubtle,
      glassSurface: glassSurface ?? this.glassSurface,
      border: border ?? this.border,
      borderStrong: borderStrong ?? this.borderStrong,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textMuted: textMuted ?? this.textMuted,
      znnGreen: znnGreen ?? this.znnGreen,
      znnInk: znnInk ?? this.znnInk,
      qsrBlue: qsrBlue ?? this.qsrBlue,
      qsrInk: qsrInk ?? this.qsrInk,
      ztsMagenta: ztsMagenta ?? this.ztsMagenta,
      pinkInk: pinkInk ?? this.pinkInk,
      warning: warning ?? this.warning,
      warningSurface: warningSurface ?? this.warningSurface,
      warningBorder: warningBorder ?? this.warningBorder,
      error: error ?? this.error,
      errorSurface: errorSurface ?? this.errorSurface,
      errorBorder: errorBorder ?? this.errorBorder,
      successSurface: successSurface ?? this.successSurface,
      successForeground: successForeground ?? this.successForeground,
      infoSurface: infoSurface ?? this.infoSurface,
      infoForeground: infoForeground ?? this.infoForeground,
      releaseSurface: releaseSurface ?? this.releaseSurface,
      releaseForeground: releaseForeground ?? this.releaseForeground,
      railActiveSurface: railActiveSurface ?? this.railActiveSurface,
      heroGlowLeft: heroGlowLeft ?? this.heroGlowLeft,
      heroGlowRight: heroGlowRight ?? this.heroGlowRight,
      ambientGreen: ambientGreen ?? this.ambientGreen,
      ambientViolet: ambientViolet ?? this.ambientViolet,
      ambientBlue: ambientBlue ?? this.ambientBlue,
      gradientButtonForeground:
          gradientButtonForeground ?? this.gradientButtonForeground,
      onZnn: onZnn ?? this.onZnn,
      modalBarrierColor: modalBarrierColor ?? this.modalBarrierColor,
    );
  }

  @override
  SyriusThemeTokens lerp(ThemeExtension<SyriusThemeTokens>? other, double t) {
    if (other is! SyriusThemeTokens) {
      return this;
    }
    return SyriusThemeTokens(
      shellBackground: Color.lerp(shellBackground, other.shellBackground, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceElevated: Color.lerp(surfaceElevated, other.surfaceElevated, t)!,
      surfaceLevel3: Color.lerp(surfaceLevel3, other.surfaceLevel3, t)!,
      surfaceSubtle: Color.lerp(surfaceSubtle, other.surfaceSubtle, t)!,
      glassSurface: Color.lerp(glassSurface, other.glassSurface, t)!,
      border: Color.lerp(border, other.border, t)!,
      borderStrong: Color.lerp(borderStrong, other.borderStrong, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      znnGreen: Color.lerp(znnGreen, other.znnGreen, t)!,
      znnInk: Color.lerp(znnInk, other.znnInk, t)!,
      qsrBlue: Color.lerp(qsrBlue, other.qsrBlue, t)!,
      qsrInk: Color.lerp(qsrInk, other.qsrInk, t)!,
      ztsMagenta: Color.lerp(ztsMagenta, other.ztsMagenta, t)!,
      pinkInk: Color.lerp(pinkInk, other.pinkInk, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      warningSurface: Color.lerp(warningSurface, other.warningSurface, t)!,
      warningBorder: Color.lerp(warningBorder, other.warningBorder, t)!,
      error: Color.lerp(error, other.error, t)!,
      errorSurface: Color.lerp(errorSurface, other.errorSurface, t)!,
      errorBorder: Color.lerp(errorBorder, other.errorBorder, t)!,
      successSurface: Color.lerp(successSurface, other.successSurface, t)!,
      successForeground: Color.lerp(
        successForeground,
        other.successForeground,
        t,
      )!,
      infoSurface: Color.lerp(infoSurface, other.infoSurface, t)!,
      infoForeground: Color.lerp(infoForeground, other.infoForeground, t)!,
      releaseSurface: Color.lerp(releaseSurface, other.releaseSurface, t)!,
      releaseForeground: Color.lerp(
        releaseForeground,
        other.releaseForeground,
        t,
      )!,
      railActiveSurface: Color.lerp(
        railActiveSurface,
        other.railActiveSurface,
        t,
      )!,
      heroGlowLeft: Color.lerp(heroGlowLeft, other.heroGlowLeft, t)!,
      heroGlowRight: Color.lerp(heroGlowRight, other.heroGlowRight, t)!,
      ambientGreen: Color.lerp(ambientGreen, other.ambientGreen, t)!,
      ambientViolet: Color.lerp(ambientViolet, other.ambientViolet, t)!,
      ambientBlue: Color.lerp(ambientBlue, other.ambientBlue, t)!,
      gradientButtonForeground: Color.lerp(
        gradientButtonForeground,
        other.gradientButtonForeground,
        t,
      )!,
      onZnn: Color.lerp(onZnn, other.onZnn, t)!,
      modalBarrierColor: Color.lerp(
        modalBarrierColor,
        other.modalBarrierColor,
        t,
      )!,
    );
  }
}
