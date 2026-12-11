import 'package:flutter/foundation.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/exceptions/exceptions.dart';

const String _kDefaultMessage = 'No rewards in the last week';

/// A [SyriusException] used when there are no rewards in the last week.
@immutable
class NoRewardsLastWeekException extends SyriusException {
  /// Creates a [NoRewardsLastWeekException] instance.
  NoRewardsLastWeekException({String message = _kDefaultMessage})
    : super(message);

  @override
  String localizedMessage(AppLocalizations l10n) =>
      message == _kDefaultMessage ? l10n.noRewardsInLastWeek : message;

  @override
  bool operator ==(Object other) {
    return other is NoRewardsLastWeekException &&
        other.runtimeType == runtimeType &&
        other.message == message;
  }

  @override
  int get hashCode => message.hashCode;
}
