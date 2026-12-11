import 'package:flutter/foundation.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';

const String _kDefaultMessage = 'Something went wrong';

/// A class to be used as a generic exception when something unexpected goes
/// wrong.
@immutable
class FailureException extends SyriusException {
  /// Creates a [FailureException] instance.
  FailureException({String message = _kDefaultMessage}) : super(message);

  @override
  String localizedMessage(AppLocalizations l10n) =>
      message == _kDefaultMessage ? l10n.somethingWentWrong : message;

  @override
  bool operator ==(Object other) {
    return other is FailureException &&
        other.runtimeType == runtimeType &&
        other.message == message;
  }

  @override
  int get hashCode => message.hashCode;
}
