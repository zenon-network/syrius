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

  /// Muted foreground color for secondary labels and subtitles (`--dim` dark).
  static const Color subtitleColor = Color(0xFFA5AAA5);

  /// Warning/alert notification accent color (`--warn` dark).
  static const Color alertNotification = Color(0xFFDAB544);

  /// Container fill color on the wallet access screen (`--card` dark).
  static const Color accessWalletContainersGray = Color(0xFF262726);
}
