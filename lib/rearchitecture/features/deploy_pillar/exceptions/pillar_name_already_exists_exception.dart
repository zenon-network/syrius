import 'package:flutter/foundation.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/exceptions/exceptions.dart';

const String _kDefaultMessage = 'Pillar name already exists';

/// A [SyriusException] used when a pillar name is already registered.
@immutable
class PillarNameAlreadyExistsException extends SyriusException {
  /// Creates a [PillarNameAlreadyExistsException] instance.
  PillarNameAlreadyExistsException({String message = _kDefaultMessage})
    : super(message);

  @override
  String localizedMessage(AppLocalizations l10n) =>
      message == _kDefaultMessage ? l10n.pillarNameAlreadyExists : message;

  @override
  bool operator ==(Object other) {
    return other is PillarNameAlreadyExistsException &&
        other.runtimeType == runtimeType &&
        other.message == message;
  }

  @override
  int get hashCode => message.hashCode;
}
