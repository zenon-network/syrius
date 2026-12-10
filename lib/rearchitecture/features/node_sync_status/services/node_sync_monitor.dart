import 'package:logging/logging.dart';
import 'package:zenon_syrius_wallet_flutter/rearchitecture/utils/extensions/sync_info_extension.dart';
import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Provides current node sync information while coalescing concurrent requests
/// and caching fresh snapshots for a short TTL.
class NodeSyncMonitor {
  /// Creates a monitor backed by the provided Zenon client.
  NodeSyncMonitor({
    required this._zenon,
    this.cacheTtl = defaultCacheTtl,
    int Function()? nowMsProvider,
  }) : _nowMs = nowMsProvider ?? _defaultNowMs;

  /// Default short cache TTL shared across concurrent/near-concurrent callers.
  static const Duration defaultCacheTtl = Duration(seconds: 3);

  final Zenon _zenon;

  /// Time-to-live for cached `stats.syncInfo` responses.
  final Duration cacheTtl;

  final int Function() _nowMs;
  final Logger _logger = Logger('NodeSyncMonitor');

  Future<SyncInfo>? _inFlightRequest;
  SyncInfo? _cachedSyncInfo;
  int? _cachedAtMs;
  int _cacheEpoch = 0;

  static int _defaultNowMs() => DateTime.now().millisecondsSinceEpoch;

  /// The [Zenon] client backing this monitor.
  Zenon get zenon => _zenon;

  /// Clears any cached sync snapshot and invalidates in-flight cache writes
  /// (e.g. on node switch or WebSocket session reset).
  void invalidate() {
    _cacheEpoch += 1;
    _cachedSyncInfo = null;
    _cachedAtMs = null;
    _inFlightRequest = null;
  }

  /// Fetches current sync information, serving a fresh short-TTL cached
  /// snapshot when available or sharing any request already in flight.
  Future<SyncInfo> fetch({bool forceRefresh = false}) {
    if (!forceRefresh &&
        cacheTtl > Duration.zero &&
        _cachedSyncInfo != null &&
        _cachedAtMs != null) {
      if (_nowMs() - _cachedAtMs! < cacheTtl.inMilliseconds) {
        return Future<SyncInfo>.value(_cachedSyncInfo!);
      }
      _cachedSyncInfo = null;
      _cachedAtMs = null;
    }
    if (_inFlightRequest != null) {
      return _inFlightRequest!;
    }
    final int epoch = _cacheEpoch;
    final Future<SyncInfo> request = _fetch(epoch);
    _inFlightRequest = request;
    return request;
  }

  /// Whether the node is synced or fewer than three momentums behind.
  Future<bool> isNodeSynced() async {
    try {
      final SyncInfo syncInfo = await fetch();
      return syncInfo.isSynced;
    } on Object catch (error, stackTrace) {
      _logger.log(Level.WARNING, 'isNodeSynced', error, stackTrace);
      return false;
    }
  }

  Future<SyncInfo> _fetch(int epoch) async {
    try {
      final SyncInfo info = await Future<SyncInfo>.sync(_zenon.stats.syncInfo);
      if (epoch == _cacheEpoch && cacheTtl > Duration.zero) {
        _cachedSyncInfo = info;
        _cachedAtMs = _nowMs();
      }
      return info;
    } finally {
      if (epoch == _cacheEpoch) {
        _inFlightRequest = null;
      }
    }
  }
}
