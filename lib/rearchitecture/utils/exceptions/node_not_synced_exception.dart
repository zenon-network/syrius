import 'package:flutter/foundation.dart';
import 'package:zenon_syrius_wallet_flutter/l10n/app_localizations.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/utils.dart';

const String _kDefaultMessage = 'Node is not synced';

/// An exception thrown when the node is not synced.
@immutable
class NodeNotSyncedException extends SyriusException {
  /// Creates a [NodeNotSyncedException] instance.
  NodeNotSyncedException({String message = _kDefaultMessage}) : super(message);

  @override
  String localizedMessage(AppLocalizations l10n) =>
      message == _kDefaultMessage ? l10n.nodeNotSynced : message;

  @override
  bool operator ==(Object other) {
    return other is NodeNotSyncedException &&
        other.runtimeType == runtimeType &&
        other.message == message;
  }

  @override
  int get hashCode => message.hashCode;
}
