import 'package:flutter/material.dart';

/// Brand, semantic, and surface color palette constants for Syrius.
class AppColors {
  /// Primary ZNN brand green accent color (`--znn`).
  static const Color znnColor = Color(0xFF4FD166);

  /// Primary QSR brand blue accent color (`--qsr`).
  static const Color qsrColor = Color(0xFF006AFF);

  /// Accent magenta/pink color used for generic ZTS tokens & Zap (`--pink`).
  static const Color ztsColor = Color(0xFFF91690);

  /// Error and destructive action highlight color (`--err`).
  static const Color errorColor = Color(0xFFF40442);

  /// Scaffold background color in light mode (`--bg` light).
  static const Color backgroundLight = Color(0xFFEAEAEA);

  /// Scaffold background color in dark mode (`--bg` dark).
  static const Color backgroundDark = Color(0xFF1B1C1B);

  /// Muted foreground color for secondary labels and subtitles (`--dim` dark).
  static const Color subtitleColor = Color(0xFFA5AAA5);

  /// Border color for the "Max" amount button (`--line` dark).
  static const Color maxAmountBorder = Color(0xFF383A38);

  /// Secondary foreground color in light mode (`--dim` light).
  static const Color lightSecondary = Color(0xFF535853);

  /// Secondary container color in light mode (`--card3` light).
  static const Color lightSecondaryContainer = Color(0xFFEEF0EE);

  /// Secondary foreground color in dark mode (`--line` dark).
  static const Color darkSecondary = Color(0xFF383A38);

  /// Secondary container color in dark mode (`--card2` dark).
  static const Color darkSecondaryContainer = Color(0xFF2E302E);

  /// Warning/alert notification accent color (`--warn` dark).
  static const Color alertNotification = Color(0xFFDAB544);

  /// Container fill color on the wallet access screen (`--card` dark).
  static const Color accessWalletContainersGray = Color(0xFF262726);

  /// Neutral gray used for inactive icons and borders (`--line` dark).
  static const Color inactiveIconsGray = Color(0xFF383A38);

  /// Primary surface color in dark mode (`--card` dark).
  static const Color darkPrimary = Color(0xFF262726);

  /// Primary container surface color in dark mode (`--card2` dark).
  static const Color darkPrimaryContainer = Color(0xFF2E302E);

  /// Primary container surface color in light mode (`--card` light).
  static const Color lightPrimaryContainer = Color(0xFFF6F7F6);

  /// Divider line color in light mode (`--line` light).
  static const Color lightDividerColor = Color(0xFFD5D8D5);

  /// Divider line color in dark mode (`--line` dark).
  static const Color darkDividerColor = Color(0xFF383A38);

  /// Fill color for text form fields in light mode (`--card2` light).
  static const Color lightTextFormFieldFill = Color(0xFFFFFFFF);

  /// Fill color for text form fields in dark mode (`--card2` dark).
  static const Color darkTextFormFieldFill = Color(0xFF2E302E);

  /// Hint text color in dark mode (`--faint` dark).
  static const Color darkHintTextColor = Color(0xFF717671);

  /// Hint text color in light mode (`--faint` light).
  static const Color lightHintTextColor = Color(0xFF858A85);

  /// Underline border color for seed phrase input cells.
  static const Color seedUnderlineBorderColor = Color.fromRGBO(99, 99, 99, 1);

  /// Background color for unselected seed phrase word choices.
  static const Color unselectedSeedChoiceColor = Color(0xFF636363);

  /// Background color for selected seed phrase word choices.
  static const Color selectedSeedChoiceColor = Color(0xFF292929);
}
