import 'package:flutter/foundation.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';

const String _kDefaultMessage = 'No delegation stats available';

/// An exception used when there are no delegation stats info available.
@immutable
class NoDelegationStatsException extends SyriusException {
  /// Creates a [NoDelegationStatsException] instance.
  NoDelegationStatsException({String message = _kDefaultMessage})
    : super(message);

  @override
  String localizedMessage(AppLocalizations l10n) =>
      message == _kDefaultMessage ? l10n.noDelegationStatsAvailable : message;

  @override
  bool operator ==(Object other) {
    return other is NoDelegationStatsException &&
        other.runtimeType == runtimeType &&
        other.message == message;
  }

  @override
  int get hashCode => message.hashCode;
}
