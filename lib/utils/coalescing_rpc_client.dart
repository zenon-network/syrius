import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:znn_sdk_dart/znn_sdk_dart.dart';

/// Read-only JSON-RPC coalescing and short-TTL caching [Client] wrapper.
///
/// Deduplicates concurrent identical read-only JSON-RPC calls (in-flight
/// coalescing) and caches successful responses for a short [ttl] (default 3s)
/// strictly for an explicit allowlist of pure read-only methods.
///
/// Mutating, subscription, and signing-critical methods (including
/// `ledger.publishRawTransaction`, `ledger.subscribe`,
/// `ledger.getFrontierAccountBlock`, `ledger.getUnconfirmedBlocksByAddress`,
/// and `embedded.plasma.getRequiredPoWForAccountBlock`) are NEVER cached or
/// coalesced. Calling `ledger.publishRawTransaction` automatically invalidates
/// all cached responses and bumps the cache epoch so in-flight pre-publish
/// reads cannot repopulate stale entries.
class CoalescingRpcClient implements Client {
  /// Creates a [CoalescingRpcClient] wrapping [innerClient].
  CoalescingRpcClient(
    this.innerClient, {
    this.ttl = defaultTtl,
    this.maxCacheEntries = defaultMaxCacheEntries,
    int Function()? nowMsProvider,
  }) : _nowMs = nowMsProvider ?? _defaultNowMs;

  /// Default response cache TTL (well below the 10-second momentum interval).
  static const Duration defaultTtl = Duration(seconds: 3);

  /// Default upper bound on cached entries to keep memory bounded.
  static const int defaultMaxCacheEntries = 256;

  /// Explicit never-cache denylist for mutating, subscription, and
  /// signing-critical RPC methods.
  static const Set<String> neverCacheMethods = <String>{
    'ledger.publishRawTransaction',
    'ledger.subscribe',
    'ledger.unsubscribe',
    'ledger.getFrontierAccountBlock',
    'ledger.getUnconfirmedBlocksByAddress',
    'embedded.plasma.getRequiredPoWForAccountBlock',
  };

  /// Methods eligible for in-flight coalescing only (no cross-request TTL
  /// caching), e.g. block confirmation lookups polled on short intervals.
  static const Set<String> inFlightOnlyMethods = <String>{
    'ledger.getAccountBlockByHash',
  };

  /// Explicit allowlist of pure read-only JSON-RPC methods eligible for
  /// in-flight coalescing and short-TTL response caching.
  static const Set<String> cacheableReadOnlyMethods = <String>{
    // Ledger read-only queries
    'ledger.getFrontierMomentum',
    'ledger.getAccountInfoByAddress',
    'ledger.getAccountBlocksByPage',
    'ledger.getAccountBlocksByHeight',
    'ledger.getUnreceivedBlocksByAddress',
    'ledger.getMomentumBeforeTime',
    'ledger.getMomentumByHash',
    'ledger.getMomentumsByHeight',
    'ledger.getMomentumsByPage',
    'ledger.getDetailedMomentumsByHeight',
    // Stats read-only queries
    'stats.syncInfo',
    'stats.networkInfo',
    'stats.processInfo',
    'stats.osInfo',
    // Embedded Pillar read-only queries
    'embedded.pillar.getAll',
    'embedded.pillar.getByOwner',
    'embedded.pillar.getByName',
    'embedded.pillar.checkNameAvailability',
    'embedded.pillar.getDelegatedPillar',
    'embedded.pillar.getDepositedQsr',
    'embedded.pillar.getQsrRegistrationCost',
    'embedded.pillar.getUncollectedReward',
    'embedded.pillar.getFrontierRewardByPage',
    'embedded.pillar.getPillarEpochHistory',
    'embedded.pillar.getPillarsHistoryByEpoch',
    // Embedded Plasma read-only queries
    'embedded.plasma.get',
    'embedded.plasma.getEntriesByAddress',
    'embedded.plasma.getRequiredFusionAmount',
    // Embedded Sentinel read-only queries
    'embedded.sentinel.getAllActive',
    'embedded.sentinel.getByOwner',
    'embedded.sentinel.getDepositedQsr',
    'embedded.sentinel.getUncollectedReward',
    'embedded.sentinel.getFrontierRewardByPage',
    // Embedded Stake read-only queries
    'embedded.stake.getEntriesByAddress',
    'embedded.stake.getUncollectedReward',
    'embedded.stake.getFrontierRewardByPage',
    // Embedded Token read-only queries
    'embedded.token.getAll',
    'embedded.token.getByOwner',
    'embedded.token.getByZts',
    // Embedded Accelerator read-only queries
    'embedded.accelerator.getAll',
    'embedded.accelerator.getProjectById',
    'embedded.accelerator.getPhaseById',
    'embedded.accelerator.getPillarVotes',
    'embedded.accelerator.getVoteBreakdown',
    // Embedded Spork / HTLC / Swap / Liquidity / Bridge read-only queries
    'embedded.spork.getAll',
    'embedded.htlc.getById',
    'embedded.htlc.getProxyUnlockStatus',
    'embedded.swap.getAssets',
    'embedded.swap.getAssetsByKeyIdHash',
    'embedded.swap.getLegacyPillars',
    'embedded.liquidity.getLiquidityInfo',
    'embedded.liquidity.getSecurityInfo',
    'embedded.liquidity.getTimeChallengesInfo',
    'embedded.liquidity.getLiquidityStakeEntriesByAddress',
    'embedded.liquidity.getUncollectedReward',
    'embedded.liquidity.getFrontierRewardByPage',
    'embedded.bridge.getBridgeInfo',
    'embedded.bridge.getSecurityInfo',
    'embedded.bridge.getTimeChallengesInfo',
    'embedded.bridge.getOrchestratorInfo',
    'embedded.bridge.getNetworkInfo',
    'embedded.bridge.getAllNetworks',
    'embedded.bridge.getWrapTokenRequestById',
    'embedded.bridge.getAllWrapTokenRequests',
    'embedded.bridge.getAllWrapTokenRequestsByToAddress',
    'embedded.bridge.getAllWrapTokenRequestsByToAddressNetworkClassAndChainId',
    'embedded.bridge.getAllUnsignedWrapTokenRequests',
    'embedded.bridge.getUnwrapTokenRequestByHashAndLog',
    'embedded.bridge.getAllUnwrapTokenRequests',
    'embedded.bridge.getAllUnwrapTokenRequestsByToAddress',
    'embedded.bridge.getFeeTokenPair',
  };

  /// Underlying RPC transport wrapped by this client.
  final Client innerClient;

  /// Time-to-live for cached read-only responses.
  final Duration ttl;

  /// Maximum number of cached response entries retained at once.
  final int maxCacheEntries;

  final int Function() _nowMs;
  final LinkedHashMap<String, _CachedRpcEntry> _cache =
      LinkedHashMap<String, _CachedRpcEntry>();
  final Map<String, Future<dynamic>> _inFlight = <String, Future<dynamic>>{};
  int _cacheEpoch = 0;

  static int _defaultNowMs() => DateTime.now().millisecondsSinceEpoch;

  /// Returns `true` when [method] is allowed to be cached across requests for
  /// [ttl].
  static bool isCacheableReadOnlyMethod(String method) {
    if (_isDeniedMethod(method)) {
      return false;
    }
    return cacheableReadOnlyMethods.contains(method);
  }

  /// Returns `true` when [method] may share an identical in-flight request.
  static bool isCoalesceableMethod(String method) {
    if (_isDeniedMethod(method)) {
      return false;
    }
    return cacheableReadOnlyMethods.contains(method) ||
        inFlightOnlyMethods.contains(method);
  }

  static bool _isDeniedMethod(String method) {
    if (neverCacheMethods.contains(method)) {
      return true;
    }
    final String lower = method.toLowerCase();
    return lower.startsWith('subscribe.') ||
        lower.contains('subscribe') ||
        lower.contains('publish') ||
        lower.contains('send');
  }

  /// Number of currently cached response entries.
  int get cacheSize => _cache.length;

  /// Number of currently tracked in-flight requests.
  int get inFlightCount => _inFlight.length;

  /// Clears all cached responses and advances the cache epoch so any in-flight
  /// requests started before this invalidation will not populate the cache.
  void invalidateAll() {
    _cacheEpoch += 1;
    _cache.clear();
    _inFlight.clear();
  }

  /// Alias for [invalidateAll].
  void invalidate() => invalidateAll();

  /// Invalidates cached responses (and in-flight coalescing keys) matching
  /// [method], advancing the cache epoch so stale in-flight completions are
  /// not written back.
  void invalidateMethod(String method) {
    final String prefix = '$method|';
    _cacheEpoch += 1;
    _cache.removeWhere((String key, _) => key.startsWith(prefix));
    _inFlight.removeWhere((String key, _) => key.startsWith(prefix));
  }

  /// Invalidates cached responses whose serialized key contains [substring]
  /// (for example, a specific Bech32 address).
  void invalidateContaining(String substring) {
    if (substring.isEmpty) {
      return;
    }
    _cacheEpoch += 1;
    _cache.removeWhere((String key, _) => key.contains(substring));
    _inFlight.removeWhere((String key, _) => key.contains(substring));
  }

  @override
  Future<dynamic> sendRequest(String method, [dynamic parameters]) {
    if (method == 'ledger.publishRawTransaction') {
      invalidateAll();
      final Future<dynamic> publishFuture = Future<dynamic>.sync(
        () => innerClient.sendRequest(method, parameters),
      );
      return publishFuture.whenComplete(invalidateAll);
    }

    if (!isCoalesceableMethod(method)) {
      return innerClient.sendRequest(method, parameters);
    }

    final String key = _buildKey(method, parameters);
    final bool allowTtlCache =
        ttl > Duration.zero && isCacheableReadOnlyMethod(method);

    if (allowTtlCache) {
      final _CachedRpcEntry? cached = _cache[key];
      if (cached != null) {
        final int nowMs = _nowMs();
        if (nowMs - cached.storedAtMs < ttl.inMilliseconds) {
          // Refresh insertion order for LRU eviction.
          _cache
            ..remove(key)
            ..[key] = cached;
          return Future<dynamic>.value(cached.value);
        }
        _cache.remove(key);
      }
    }

    final Future<dynamic>? existing = _inFlight[key];
    if (existing != null) {
      return existing;
    }

    final int requestEpoch = _cacheEpoch;
    final Future<dynamic> request = _dispatch(
      key: key,
      method: method,
      parameters: parameters,
      allowTtlCache: allowTtlCache,
      requestEpoch: requestEpoch,
    );
    _inFlight[key] = request;
    return request;
  }

  Future<dynamic> _dispatch({
    required String key,
    required String method,
    required dynamic parameters,
    required bool allowTtlCache,
    required int requestEpoch,
  }) async {
    try {
      final dynamic result = await Future<dynamic>.sync(
        () => innerClient.sendRequest(method, parameters),
      );
      if (allowTtlCache && requestEpoch == _cacheEpoch) {
        _storeCacheEntry(key, result);
      }
      return result;
    } finally {
      if (requestEpoch == _cacheEpoch) {
        unawaited(_inFlight.remove(key));
      }
    }
  }

  void _storeCacheEntry(String key, dynamic value) {
    if (maxCacheEntries <= 0) {
      return;
    }
    _cache.remove(key);
    while (_cache.length >= maxCacheEntries) {
      _cache.remove(_cache.keys.first);
    }
    _cache[key] = _CachedRpcEntry(value: value, storedAtMs: _nowMs());
  }

  static String _buildKey(String method, dynamic parameters) {
    final List<dynamic> normalizedParams = parameters is List<dynamic>
        ? parameters
        : (parameters == null ? const <dynamic>[] : <dynamic>[parameters]);
    String paramsJson;
    try {
      paramsJson = jsonEncode(normalizedParams);
    } on Object {
      paramsJson = normalizedParams.toString();
    }
    return '$method|$paramsJson';
  }
}

class _CachedRpcEntry {
  const _CachedRpcEntry({required this.value, required this.storedAtMs});

  final dynamic value;
  final int storedAtMs;
}

/// Wraps [client]'s read-only API surfaces (`ledger`, `stats`, `embedded`) with
/// a [CoalescingRpcClient] delegating to `client.wsClient`, while leaving
/// `client.subscribe` wired directly to `client.wsClient`.
///
/// Idempotent when `client.ledger.client` already wraps the same
/// `client.wsClient`. Safely returns `null` without side effects when [client]
/// is a mock whose sub-APIs do not expose a concrete underlying `Client`.
CoalescingRpcClient? installCoalescingRpcClient(
  Zenon client, {
  Duration ttl = CoalescingRpcClient.defaultTtl,
  int Function()? nowMsProvider,
}) {
  try {
    final WsClient wsClient = client.wsClient;
    final Client currentLedgerClient = client.ledger.client;
    if (currentLedgerClient is CoalescingRpcClient &&
        identical(currentLedgerClient.innerClient, wsClient)) {
      return currentLedgerClient;
    }
    final CoalescingRpcClient coalescing = CoalescingRpcClient(
      wsClient,
      ttl: ttl,
      nowMsProvider: nowMsProvider,
    );
    client.ledger.setClient(coalescing);
    client.stats.setClient(coalescing);
    client.embedded.setClient(coalescing);
    client.subscribe.setClient(wsClient);
    return coalescing;
  } on Object {
    // Mocked Zenon instances in unit tests may not have real sub-APIs or
    // initialized `client` fields; fail open without touching mocks.
    return null;
  }
}

/// Returns the active [CoalescingRpcClient] installed on [client], if any.
CoalescingRpcClient? activeCoalescingRpcClient(Zenon? client) {
  if (client == null) {
    return null;
  }
  try {
    final Client ledgerClient = client.ledger.client;
    if (ledgerClient is CoalescingRpcClient) {
      return ledgerClient;
    }
  } on Object {
    return null;
  }
  return null;
}

/// Invalidates all cached read-only RPC responses on [client], if a
/// [CoalescingRpcClient] is installed.
void invalidateCoalescingRpcCache(Zenon? client) {
  activeCoalescingRpcClient(client)?.invalidateAll();
}

/// Invalidates cached read-only RPC responses for [method] on [client], if a
/// [CoalescingRpcClient] is installed.
void invalidateCoalescingRpcMethod(Zenon? client, String method) {
  activeCoalescingRpcClient(client)?.invalidateMethod(method);
}
