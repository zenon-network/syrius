import 'package:flutter/foundation.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/features/features.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/exceptions/exceptions.dart';

const String _kDefaultMessage = 'No active staking entries';

/// An exception to be used with [StakingCubit] when there are no active
/// staking entries found on an address.
@immutable
class NoActiveStakingEntriesException extends SyriusException {
  /// Creates a [NoActiveStakingEntriesException] instance.
  NoActiveStakingEntriesException({String message = _kDefaultMessage})
    : super(message);

  @override
  String localizedMessage(AppLocalizations l10n) =>
      message == _kDefaultMessage ? l10n.noActiveStakingEntries : message;

  @override
  bool operator ==(Object other) {
    return other is NoActiveStakingEntriesException &&
        other.runtimeType == runtimeType &&
        other.message == message;
  }

  @override
  int get hashCode => message.hashCode;
}
