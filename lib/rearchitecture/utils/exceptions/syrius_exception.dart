import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';

/// A custom exception that displays only the message when printed.
class SyriusException implements Exception {
  /// Creates a [SyriusException] with a required message.
  SyriusException(this.message);

  /// The exception message.
  final String message;

  /// Returns a localized user-facing error message using [l10n].
  ///
  /// Subclasses representing localizable domain errors override this method to
  /// resolve strings from [l10n]. Unclassified exceptions fall back to
  /// [message].
  String localizedMessage(AppLocalizations l10n) => message;

  /// Returns the exception message without the 'Exception:' prefix.
  @override
  String toString() => message;
}
