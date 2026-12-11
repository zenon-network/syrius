import 'package:flutter/foundation.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/exceptions/exceptions.dart';

const String _kDefaultMessage = 'Empty balance on the selected address';

/// A [SyriusException] thrown when the selected address has no balance.
@immutable
class NoBalanceException extends SyriusException {
  /// Creates a [NoBalanceException] instance.
  NoBalanceException({String message = _kDefaultMessage}) : super(message);

  @override
  String localizedMessage(AppLocalizations l10n) => message == _kDefaultMessage
      ? l10n.emptyBalanceOnSelectedAddress
      : message;

  @override
  bool operator ==(Object other) {
    return other is NoBalanceException &&
        other.runtimeType == runtimeType &&
        other.message == message;
  }

  @override
  int get hashCode => message.hashCode;
}
