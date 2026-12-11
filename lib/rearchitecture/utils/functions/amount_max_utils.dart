import 'package:zenon_syrius_wallet_flutter/utils/extensions.dart';

/// Computes the formatted text to write into an amount input when MAX is
/// pressed, or `null` when [currentAmount] already matches the effective
/// maximum.
///
/// Negative [maxBalance] values are clamped to zero. When [currentAmount] is
/// `null` (empty or unparseable) or differs from the effective maximum (either
/// below or above it), the formatted effective maximum is returned.
String? resolveMaxAmountText({
  required BigInt maxBalance,
  required int decimals,
  required BigInt? currentAmount,
}) {
  final BigInt effectiveMax = maxBalance < BigInt.zero
      ? BigInt.zero
      : maxBalance;
  if (currentAmount == effectiveMax) {
    return null;
  }
  return effectiveMax.addDecimals(decimals);
}

/// Parses [currentText] at [decimals] precision (treating empty or invalid text
/// as `null`) and delegates to [resolveMaxAmountText].
String? resolveMaxAmountTextFromInput({
  required BigInt maxBalance,
  required int decimals,
  required String currentText,
}) {
  final String trimmed = currentText.trim();
  BigInt? currentAmount;
  if (trimmed.isNotEmpty) {
    final List<String> parts = trimmed.split('.');
    final bool validFormat =
        parts.length <= 2 &&
        (parts.length == 1 || parts[1].length <= decimals);
    if (validFormat) {
      try {
        currentAmount = trimmed.extractDecimals(decimals);
      } on Object {
        currentAmount = null;
      }
    }
  }
  return resolveMaxAmountText(
    maxBalance: maxBalance,
    decimals: decimals,
    currentAmount: currentAmount,
  );
}
