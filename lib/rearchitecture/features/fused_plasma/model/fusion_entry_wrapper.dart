import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Wraps a Plasma fusion entry with app-specific presentation state.
class FusionEntryWrapper {
  /// Creates a new [FusionEntryWrapper].
  FusionEntryWrapper({
    required this.fusionEntry,
    required this.isRevocable,
  });

  /// The SDK fusion entry.
  final FusionEntry fusionEntry;

  /// Whether the fusion entry can currently be cancelled.
  final bool isRevocable;
}
