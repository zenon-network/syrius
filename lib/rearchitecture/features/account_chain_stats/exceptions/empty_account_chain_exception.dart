import 'package:flutter/foundation.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/exceptions/exceptions.dart';

const String _kDefaultMessage = 'The account chain is empty';

/// A [SyriusException] thrown when an address has no account blocks.
@immutable
class EmptyAccountChainException extends SyriusException {
  /// Creates an [EmptyAccountChainException] instance.
  EmptyAccountChainException({String message = _kDefaultMessage})
    : super(message);

  @override
  String localizedMessage(AppLocalizations l10n) =>
      message == _kDefaultMessage ? l10n.emptyAccountChain : message;

  @override
  bool operator ==(Object other) {
    return other is EmptyAccountChainException &&
        other.runtimeType == runtimeType &&
        other.message == message;
  }

  @override
  int get hashCode => message.hashCode;
}
