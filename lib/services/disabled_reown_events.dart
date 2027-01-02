import 'package:logging/logging.dart';
import 'package:reown_core/events/i_events.dart';
import 'package:reown_core/events/models/basic_event.dart';
import 'package:reown_core/store/i_store.dart';

/// [IEvents] implementation that never records or sends usage reports.
///
/// Reown's default `Events` saves WalletConnect reports (client ID, bundle ID,
/// request method, and topic) and posts them to `pulse.walletconnect.org` the
/// next time the client starts. Syrius does not report usage, so every call is
/// ignored and reports saved by earlier versions are deleted unsent.
class DisabledReownEvents implements IEvents {
  /// Creates a [DisabledReownEvents] that clears old reports from [_storage].
  DisabledReownEvents({required this._storage});

  /// Storage key `reown_core` uses for reports waiting to be sent.
  static const String storedEventsKey = 'eventsStore';

  static final Logger _logger = Logger('DisabledReownEvents');

  final IStore<dynamic> _storage;

  @override
  Future<void> init() async {
    try {
      if (_storage.has(storedEventsKey)) {
        await _storage.delete(storedEventsKey);
      }
    } on Object catch (error, stackTrace) {
      // Unsent reports stay unsent, so a failed delete must not stop
      // WalletConnect from starting. The next start tries again.
      _logger.warning(
        'Failed to delete saved WalletConnect reports',
        error,
        stackTrace,
      );
    }
  }

  @override
  void setQueryParams(Map<String, String> queryParams) {}

  @override
  Future<void> sendEvent(BasicCoreEvent event) async {}

  @override
  Future<void> sendEventBatch(List<BasicCoreEvent> events) async {}

  @override
  Future<void> recordEvent(BasicCoreEvent event) async {}

  @override
  Future<void> sendStoredEvents() async {}
}
